import AVFoundation
import CoreMotion
import CoreImage
import UIKit
import UniformTypeIdentifiers

// La sesión, los fotogramas y la configuración se gestionan en una cola dedicada.
final class CameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                    AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.vintagecam.camera")
    private let session = AVCaptureSession()
    private let video = AVCaptureVideoDataOutput()
    private let photos = AVCapturePhotoOutput()
    private let movie = AVCaptureMovieFileOutput()
    private var micInput: AVCaptureDeviceInput?
    private var recordingMode: VideoAudioMode?
    private var videoGradeProfile = AdaptiveProfile.fixed
    var onVideoStarted: (@Sendable (AdaptiveProfile) -> Void)?
    var onVideoFinished: (@Sendable (Result<URL, Error>) -> Void)?
    private var input: AVCaptureDeviceInput?
    private var recipe = EditRecipe()
    private var profile = AdaptiveProfile.fixed
    private var lastFrame: CFTimeInterval = 0
    private var previewCost: CFTimeInterval = 0.025
    private var lastAnalysis: CFTimeInterval = 0
    private var adaptive = true
    private let composition = CompositionAnalyzer()
    private var guideEnabled = false
    private var zoomSuggestions = true
    private var guideGeneration = 0
    private var lastGuide: CFTimeInterval = 0
    private var guideResume: CFTimeInterval = 0
    var onGuidance: (@Sendable (CompositionHint?) -> Void)?
    private var position: AVCaptureDevice.Position = .back
    var onFrame: (@Sendable (CGImage) -> Void)?
    var onFlashResolved: (@Sendable (Bool) -> Void)?
    var onCapture: (@Sendable (Result<[Data], Error>) -> Void)?
    var onFaceLight: (@Sendable (Bool) -> Void)?
    private let lightAnalyzer = FaceLightAnalyzer()
    private var lightEnabled = true
    private var lightGeneration = 0
    private var lastLight: CFTimeInterval = 0
    private var burstRemaining = 0
    private var burstFrames: [Data] = []
    private var burstActive = false
    var onError: (@Sendable (String) -> Void)?
    var onZoom: (@Sendable (CGFloat, CGFloat, CGFloat, [CGFloat]) -> Void)?
    var onZoomQuality: (@Sendable (ZoomQualityInfo) -> Void)?
    private var lastZoomQuality: ZoomQualityInfo?
    private var videoZoomLimit = false
    private var lastQualityCheck: CFTimeInterval = 0
    var onCapabilities: (@Sendable (CaptureCapabilities) -> Void)?
    var onLock: (@Sendable (Bool) -> Void)?
    private var flash: CameraFlash = .auto
    private var night = false
    private let cameraMotion = CMMotionManager()
    private var sharpnessEnabled = true
    private var motionAverage = 0.0
    private var motionRisk = false
    private var riskFrames = 0
    var onMotionRisk: (@Sendable (Bool) -> Void)?
    private var captureGeneration = 0
    private var focusLocked = false

    private func zoomMultiplier(_ device: AVCaptureDevice) -> CGFloat {
        if #available(iOS 18.0, *) { return device.displayVideoZoomFactorMultiplier }
        return device.constituentDevices.first?.deviceType == .builtInUltraWideCamera ? 0.5 : 1
    }

    func setGuide(enabled: Bool, zoomSuggestions: Bool) {
        queue.async {
            self.guideEnabled = enabled
            self.zoomSuggestions = zoomSuggestions
            self.guideGeneration += 1
            self.lastGuide = 0
            self.onGuidance?(nil)
        }
    }

    private func maximumZoom(_ device: AVCaptureDevice) -> CGFloat {
        let multiplier = zoomMultiplier(device)
        return max(device.minAvailableVideoZoomFactor * multiplier,
                   CameraZoomPolicy.maximum(hardware: device.maxAvailableVideoZoomFactor * multiplier,
                                            video: videoZoomLimit))
    }

    func setVideoZoomLimit(_ enabled: Bool) {
        queue.async {
            self.videoZoomLimit = enabled
            guard let device = self.input?.device else { return }
            let limit = self.maximumZoom(device) / self.zoomMultiplier(device)
            if device.videoZoomFactor > limit {
                do {
                    try device.lockForConfiguration()
                    device.videoZoomFactor = limit
                    device.unlockForConfiguration()
                } catch { self.onError?("No se pudo limitar el zoom.") }
            }
            self.publishZoom(device)
        }
    }

    private func zoomChoices(_ device: AVCaptureDevice) -> [CGFloat] {
        let multiplier = zoomMultiplier(device)
        let minimum = device.minAvailableVideoZoomFactor * multiplier
        let maximum = maximumZoom(device)
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) * multiplier }
        let secondary = device.activeFormat.secondaryNativeResolutionZoomFactors.map { $0 * multiplier }
        let choices = ([multiplier, 1] + switches + secondary)
            .filter { $0 >= minimum - 0.001 && $0 <= maximum + 0.001 }
            .sorted()
            .reduce(into: [CGFloat]()) { result, value in
                if !result.contains(where: { abs($0-value) < 0.05 }) { result.append(value) }
            }
        return choices
    }

    private func publishZoomQuality(_ device: AVCaptureDevice) {
        let multiplier = zoomMultiplier(device)
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
        let secondary = device.activeFormat.secondaryNativeResolutionZoomFactors
        let native = ([CGFloat(1)] + switches + secondary).map { $0 * multiplier }.sorted()
        let threshold = device.activeFormat.videoZoomFactorUpscaleThreshold * multiplier
        let info = ZoomQualityInfo(native: native, upscale: threshold.isFinite && threshold > 0 ? threshold : nil)
        if info != lastZoomQuality {
            lastZoomQuality = info
            onZoomQuality?(info)
        }
    }

    private func publishZoom(_ device: AVCaptureDevice) {
        let multiplier = zoomMultiplier(device)
        publishZoomQuality(device)
        onZoom?(device.videoZoomFactor * multiplier, device.minAvailableVideoZoomFactor * multiplier,
                maximumZoom(device), zoomChoices(device))
    }

    func zoom(to displayed: CGFloat) {
        queue.async {
            guard displayed.isFinite, let device = self.input?.device else { return }
            // Let the preview settle after a manual zoom before offering new advice.
            self.guideGeneration += 1
            self.guideResume = CACurrentMediaTime() + 2
            self.onGuidance?(nil)
            let raw = displayed / self.zoomMultiplier(device)
            let factor = min(self.maximumZoom(device) / self.zoomMultiplier(device),
                             max(device.minAvailableVideoZoomFactor, raw))
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = factor
                device.unlockForConfiguration()
                self.publishZoom(device)
            } catch { self.onError?("No se pudo ajustar el zoom.") }
        }
    }

    func setLightEnabled(_ enabled: Bool) {
        queue.async {
            self.lightEnabled = enabled
            self.lightGeneration += 1
            self.lastLight = 0
            if !enabled { self.onFaceLight?(false) }
        }
    }

    func setSharpnessEnabled(_ enabled: Bool) {
        queue.async {
            self.sharpnessEnabled = enabled
            self.updateCameraMotion()
            if !enabled {
                self.motionAverage = 0
                self.motionRisk = false
                self.riskFrames = 0
                self.onMotionRisk?(false)
            }
        }
    }

    func setCaptureOptions(flash: CameraFlash, night: Bool) {
        queue.async {
            self.flash = flash
            self.night = night
            self.updateCameraMotion()
            guard let device = self.input?.device, device.isLowLightBoostSupported else { return }
            do {
                try device.lockForConfiguration()
                device.automaticallyEnablesLowLightBoostWhenAvailable = night
                device.unlockForConfiguration()
            } catch { self.onError?("No se pudo ajustar la luz baja.") }
        }
    }

    private func updateCameraMotion() {
        if (night || sharpnessEnabled) && session.isRunning && cameraMotion.isDeviceMotionAvailable {
            if !cameraMotion.isDeviceMotionActive {
                cameraMotion.deviceMotionUpdateInterval = 1.0 / 30
                cameraMotion.startDeviceMotionUpdates()
            }
        } else { cameraMotion.stopDeviceMotionUpdates() }
    }

    private func assessMotion() {
        guard sharpnessEnabled, let device = input?.device, let rate = cameraMotion.deviceMotion?.rotationRate else { return }
        let speed = sqrt(rate.x * rate.x + rate.y * rate.y + rate.z * rate.z)
        motionAverage = motionAverage * 0.65 + speed * 0.35
        let field = max(0.2, Double(device.activeFormat.videoFieldOfView) * .pi / 180)
        let exposure = CMTimeGetSeconds(device.exposureDuration)
        guard exposure.isFinite, exposure > 0 else { return }
        let smear = motionAverage * min(exposure, 0.5) * 800
            * Double(device.videoZoomFactor) / field
        let risky = motionAverage > 0.12 && smear > (motionRisk ? 0.9 : 1.5)
        if risky == motionRisk { riskFrames = 0 }
        else {
            riskFrames += 1
            if riskFrames >= (risky ? 3 : 5) {
                motionRisk = risky
                riskFrames = 0
                onMotionRisk?(risky)
            }
        }
    }

    func exposure(_ bias: Float) {
        queue.async {
            guard let device = self.input?.device else { return }
            let value = CameraCapturePolicy.exposure(bias, minimum: device.minExposureTargetBias,
                                                     maximum: device.maxExposureTargetBias)
            do {
                try device.lockForConfiguration()
                device.setExposureTargetBias(value, completionHandler: nil)
                device.unlockForConfiguration()
            } catch { self.onError?("No se pudo ajustar la exposición.") }
        }
    }

    func lockFocus() {
        queue.async {
            guard let device = self.input?.device,
                  device.isFocusModeSupported(.locked), device.isExposureModeSupported(.locked) else { return }
            do {
                try device.lockForConfiguration()
                device.focusMode = .locked
                device.exposureMode = .locked
                device.unlockForConfiguration()
                self.focusLocked = true
                self.onLock?(true)
            } catch { self.onError?("No se pudo bloquear el enfoque.") }
        }
    }

    func focus(at point: CGPoint) {
        queue.async {
            guard let device = self.input?.device else { return }
            // Video buffers are rotated 90° for portrait display and mirrored for the front camera.
            let sensor = CameraCapturePolicy.sensorPoint(point, front: self.position == .front)
            do {
                try device.lockForConfiguration()
                self.focusLocked = false
                self.onLock?(false)
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = sensor
                    if device.isFocusModeSupported(.autoFocus) { device.focusMode = .autoFocus }
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = sensor
                    if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                }
                device.unlockForConfiguration()
            } catch { self.onError?("No se pudo ajustar el enfoque.") }
        }
    }

    func update(_ recipe: EditRecipe, adaptive: Bool) {
        queue.async {
            self.recipe = recipe
            self.adaptive = adaptive
            self.lastAnalysis = 0
        }
    }

    func start() {
        queue.async {
            // Keep other apps' audio playing during photo capture.
            if #available(iOS 18.0, *) {
                self.session.configuresApplicationAudioSessionToMixWithOthers = true
            } else {
                self.session.automaticallyConfiguresApplicationAudioSession = false
                try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            }
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                self.onError?("Permite el acceso a la cámara en Ajustes.")
                return
            }
            if self.input == nil { self.configure(position: self.position) }
            if self.input != nil && !self.session.isRunning { self.session.startRunning() }
            self.updateCameraMotion()
        }
    }

    func startVideo(mode: VideoAudioMode) {
        queue.async {
            guard self.session.isRunning, !self.movie.isRecording else { return }
            do {
                self.session.automaticallyConfiguresApplicationAudioSession = false
                let audio = AVAudioSession.sharedInstance()
                if mode.usesMicrophone {
                    try audio.setCategory(.playAndRecord, mode: .videoRecording,
                        options: [.defaultToSpeaker, .allowBluetooth])
                } else {
                    try audio.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                }
                try audio.setActive(true)
                self.session.beginConfiguration()
                var configured = false
                defer { if !configured { self.session.commitConfiguration() } }
                if #available(iOS 18.0, *) {
                    self.session.configuresApplicationAudioSessionToMixWithOthers = !mode.usesMicrophone
                }
                if self.session.canSetSessionPreset(.high) { self.session.sessionPreset = .high }
                if mode.usesMicrophone {
                    guard let mic = AVCaptureDevice.default(for: .audio) else { throw VideoAudioExporter.Failure.unavailable }
                    let input = try AVCaptureDeviceInput(device: mic)
                    guard self.session.canAddInput(input) else { throw VideoAudioExporter.Failure.unavailable }
                    self.session.addInput(input)
                    self.micInput = input
                }
                guard self.session.canAddOutput(self.movie) else { throw VideoAudioExporter.Failure.export }
                self.session.addOutput(self.movie)
                if let connection = self.movie.connection(with: .video) {
                    if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .auto }
                    if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                    if connection.isVideoMirroringSupported {
                        connection.automaticallyAdjustsVideoMirroring = false
                        connection.isVideoMirrored = self.position == .front
                    }
                }
                self.session.commitConfiguration()
                configured = true
                self.recordingMode = mode
                self.videoZoomLimit = true
                if let device = self.input?.device { self.publishZoom(device) }
                self.videoGradeProfile = self.adaptive ? self.profile : .fixed
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
                self.movie.startRecording(to: url, recordingDelegate: self)
            } catch {
                self.restorePhotoSession()
                self.onVideoFinished?(.failure(error))
            }
        }
    }

    private func restorePhotoSession() {
        session.beginConfiguration()
        if session.outputs.contains(movie) { session.removeOutput(movie) }
        if let micInput { session.removeInput(micInput) }
        micInput = nil
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        if #available(iOS 18.0, *) {
            session.configuresApplicationAudioSessionToMixWithOthers = true
            session.automaticallyConfiguresApplicationAudioSession = true
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        }
        session.commitConfiguration()
        recordingMode = nil
        let audio = AVAudioSession.sharedInstance()
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
    }

    func stopVideo() {
        queue.async { if self.movie.isRecording { self.movie.stopRecording() } }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        queue.async { self.onVideoStarted?(self.videoGradeProfile) }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        queue.async {
            self.restorePhotoSession()
            if let error, (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
                self.onVideoFinished?(.failure(error))
            } else { self.onVideoFinished?(.success(outputFileURL)) }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.lastFrame = 0
            self.captureGeneration += 1
            self.burstRemaining = 0
            self.burstFrames = []
            self.cameraMotion.stopDeviceMotionUpdates()
            self.motionAverage = 0
            self.motionRisk = false
            self.riskFrames = 0
            self.onMotionRisk?(false)
        }
    }

    private func configure(position: AVCaptureDevice.Position) {
        let candidates: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            : [.builtInTrueDepthCamera, .builtInWideAngleCamera]
        guard let device = candidates.compactMap({ AVCaptureDevice.default($0, for: .video, position: position) }).first,
              let next = try? AVCaptureDeviceInput(device: device) else {
            onError?("No se encontró una cámara disponible.")
            return
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        let previous = input
        if let previous { session.removeInput(previous) }
        guard session.canAddInput(next) else {
            if let previous, session.canAddInput(previous) { session.addInput(previous) }
            onError?("No se pudo cambiar de cámara.")
            return
        }
        session.addInput(next)
        input = next
        self.position = position
        if !session.outputs.contains(video) {
            video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            video.alwaysDiscardsLateVideoFrames = true
            video.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(video) else { onError?("No se pudo iniciar la vista previa."); return }
            session.addOutput(video)
        }
        if !session.outputs.contains(photos) {
            guard session.canAddOutput(photos) else { onError?("No se pudo iniciar la captura."); return }
            session.addOutput(photos)
        }
        photos.maxPhotoQualityPrioritization = .quality
        for output in [video as AVCaptureOutput, photos as AVCaptureOutput] {
            if let connection = output.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = position == .front
                }
            }
        }
        do {
            try device.lockForConfiguration()
            if device.isLowLightBoostSupported { device.automaticallyEnablesLowLightBoostWhenAvailable = night }
            let normal = 1 / zoomMultiplier(device)
            device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, normal))
            device.unlockForConfiguration()
        } catch { onError?("No se pudo establecer el zoom inicial.") }
        focusLocked = false
        onLock?(false)
        let supportedFlash = CameraFlash.allCases.filter { photos.supportedFlashModes.contains($0.mode) }
        onCapabilities?(CaptureCapabilities(heif: photos.availablePhotoCodecTypes.contains(.hevc),
            flash: supportedFlash.isEmpty ? [.off] : supportedFlash,
            minBias: device.minExposureTargetBias, maxBias: device.maxExposureTargetBias,
            canLock: device.isFocusModeSupported(.locked) && device.isExposureModeSupported(.locked),
            lowLightBoost: device.isLowLightBoostSupported))
        publishZoom(device)
        lastAnalysis = 0
        guideGeneration += 1
        lastGuide = 0
        onGuidance?(nil)
    }

    func switchCamera() {
        queue.async { self.configure(position: self.position == .back ? .front : .back) }
    }

    func capture(burst: Bool) {
        queue.async {
            self.captureGeneration += 1
            self.burstActive = burst
            self.burstRemaining = burst ? 3 : 1
            self.burstFrames = []
            self.waitForStability(attempt: 0, generation: self.captureGeneration)
        }
    }

    // Wait at most one second in night mode for a steadier handheld exposure.
    private func waitForStability(attempt: Int, generation: Int) {
        guard generation == captureGeneration else { return }
        guard session.isRunning, session.outputs.contains(photos) else {
            onError?("La cámara todavía no está lista.")
            return
        }
        if night, attempt < 5, let rate = cameraMotion.deviceMotion?.rotationRate,
           sqrt(rate.x * rate.x + rate.y * rate.y + rate.z * rate.z) > 0.10 {
            queue.asyncAfter(deadline: .now() + 0.2) {
                self.waitForStability(attempt: attempt + 1, generation: generation)
            }
            return
        }
        takePhoto()
    }

    private func takePhoto() {
        let codec: AVVideoCodecType = photos.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: codec])
        settings.photoQualityPrioritization = burstActive ? .balanced : .quality
        let supported = CameraFlash.allCases.filter { photos.supportedFlashModes.contains($0.mode) }
        settings.flashMode = CameraCapturePolicy.flash(flash, night: night, burst: burstActive,
                                                      supported: supported).mode
        photos.capturePhoto(with: settings, delegate: self)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        // Aim for a fluid video preview while bounding work on slower devices.
        let interval = recordingMode == nil ? 1.0 / 12 : max(1.0 / 24, min(1.0 / 12, previewCost * 1.25))
        guard now - lastFrame >= interval, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now
        if now - lastQualityCheck >= 1, let device = input?.device {
            lastQualityCheck = now
            publishZoomQuality(device)
        }
        assessMotion()
        autoreleasepool {
            let source = CIImage(cvPixelBuffer: buffer)
            let framed = recipe.crop.apply(to: source)
            let scale = min(1, 800 / max(framed.extent.width, framed.extent.height))
            let small = framed.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if lightEnabled, now - lastLight >= 1 {
                lastLight = now
                let generation = lightGeneration
                lightAnalyzer.submit(small) { [weak self] dark in
                    guard let self else { return }
                    self.queue.async {
                        guard self.lightEnabled, self.lightGeneration == generation else { return }
                        self.onFaceLight?(dark)
                    }
                }
            }
            if guideEnabled, now >= guideResume, now - lastGuide >= 0.8, let device = input?.device {
                lastGuide = now
                let generation = guideGeneration
                let zoom = device.videoZoomFactor * zoomMultiplier(device)
                let choices = zoomSuggestions ? zoomChoices(device) : []
                composition.submit(small, zoom: zoom, choices: choices) { [weak self] hint in
                    guard let self else { return }
                    self.queue.async {
                        guard self.guideEnabled, self.guideGeneration == generation else { return }
                        self.onGuidance?(hint)
                    }
                }
            }
            if adaptive && now - lastAnalysis > 0.35 {
                let next = AdaptiveLook.analyze(small, fast: true)
                if lastAnalysis == 0 {
                    profile = next
                } else {
                    profile = AdaptiveProfile(scene: next.scene,
                        exposure: profile.exposure * 0.65 + next.exposure * 0.35,
                        grainScale: profile.grainScale * 0.65 + next.grainScale * 0.35,
                        warmthCorrection: profile.warmthCorrection * 0.65 + next.warmthCorrection * 0.35)
                }
                lastAnalysis = now
            }
            let previewProfile = recordingMode != nil ? videoGradeProfile : (adaptive ? profile : .fixed)
            let result = PhotoFilter.grade(small, recipe: recipe, profile: previewProfile, textureScale: 0.6)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let image = MetalGrade.context.createCGImage(result, from: result.extent.integral,
                                                               format: .RGBA8, colorSpace: space) else { return }
            onFrame?(image)
        }
        previewCost = previewCost * 0.8 + (CACurrentMediaTime() - now) * 0.2
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let data = photo.fileDataRepresentation()
        let flashUsed = photo.resolvedSettings.isFlashEnabled
        queue.async {
            self.onFlashResolved?(flashUsed)
            guard self.burstRemaining > 0 else { return }
            if error == nil, let data { self.burstFrames.append(data) }
            self.burstRemaining -= 1
            if self.burstRemaining > 0 {
                self.takePhoto()
            } else if !self.burstFrames.isEmpty {
                let frames = self.burstFrames
                self.burstFrames = []
                self.onCapture?(.success(frames))
            } else {
                self.onCapture?(.failure(error ?? PhotoFilter.Failure.encode))
            }
        }
    }
}
