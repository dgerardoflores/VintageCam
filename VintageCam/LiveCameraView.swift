import AVFoundation
import CoreMotion
import CoreImage
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import MediaPlayer

private enum CameraFlash: String, CaseIterable, Sendable {
    case auto, on, off
    var mode: AVCaptureDevice.FlashMode {
        switch self { case .auto: return .auto; case .on: return .on; case .off: return .off }
    }
    var title: String {
        switch self { case .auto: return "Automático"; case .on: return "Activado"; case .off: return "Apagado" }
    }
    var symbol: String {
        switch self { case .auto: return "bolt.badge.a"; case .on: return "bolt.fill"; case .off: return "bolt.slash" }
    }
}

private enum ZoomQuality: Equatable, Sendable {
    case native, standard, digital, unknown

    var title: String {
        switch self {
        case .native: return "Punto nativo"
        case .standard: return "Ampliación moderada"
        case .digital: return "Posible pérdida de detalle"
        case .unknown: return "Calidad sin estimar"
        }
    }

    var symbol: String {
        switch self {
        case .native: return "checkmark.circle"
        case .standard: return "circle"
        case .digital: return "exclamationmark.triangle"
        case .unknown: return "questionmark.circle"
        }
    }
}

private struct ZoomQualityInfo: Equatable, Sendable {
    var native: [CGFloat] = []
    var upscale: CGFloat?

    func quality(at zoom: CGFloat) -> ZoomQuality {
        guard zoom.isFinite, zoom > 0 else { return .unknown }
        if native.contains(where: { abs($0 - zoom) <= max(0.015, $0 * 0.01) }) {
            return .native
        }
        guard let upscale else { return .unknown }
        return zoom > upscale + 0.015 ? .digital : .standard
    }
}

private struct CaptureCapabilities: Sendable {
    var heif = false
    var flash: [CameraFlash] = [.off]
    var minBias: Float = 0
    var maxBias: Float = 0
    var canLock = false
    var lowLightBoost = false
}

// La sesión, los fotogramas y la configuración se gestionan en una cola dedicada.
private final class CameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                    AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.vintagecam.camera")
    private let session = AVCaptureSession()
    private let video = AVCaptureVideoDataOutput()
    private let photos = AVCapturePhotoOutput()
    private let movie = AVCaptureMovieFileOutput()
    private var micInput: AVCaptureDeviceInput?
    private var recordingMode: VideoAudioMode?
    var onVideoStarted: (@Sendable () -> Void)?
    var onVideoFinished: (@Sendable (Result<URL, Error>) -> Void)?
    private var input: AVCaptureDeviceInput?
    private var recipe = EditRecipe()
    private var profile = AdaptiveProfile.fixed
    private var lastFrame: CFTimeInterval = 0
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
    var onCapture: (@Sendable (Result<Data, Error>) -> Void)?
    var onError: (@Sendable (String) -> Void)?
    var onZoom: (@Sendable (CGFloat, CGFloat, CGFloat, [CGFloat]) -> Void)?
    var onZoomQuality: (@Sendable (ZoomQualityInfo) -> Void)?
    private var lastZoomQuality: ZoomQualityInfo?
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

    private func zoomChoices(_ device: AVCaptureDevice) -> [CGFloat] {
        let multiplier = zoomMultiplier(device)
        let minimum = device.minAvailableVideoZoomFactor * multiplier
        let maximum = device.maxAvailableVideoZoomFactor * multiplier
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) * multiplier }
        let secondary = device.activeFormat.secondaryNativeResolutionZoomFactors.map { $0 * multiplier }
        let choices = ([0.5, 1, 2, 3, 5] as [CGFloat] + switches + secondary)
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
                device.maxAvailableVideoZoomFactor * multiplier, zoomChoices(device))
    }

    func zoom(to displayed: CGFloat) {
        queue.async {
            guard let device = self.input?.device else { return }
            // Let the preview settle after a manual zoom before offering new advice.
            self.guideGeneration += 1
            self.guideResume = CACurrentMediaTime() + 2
            self.onGuidance?(nil)
            let raw = displayed / self.zoomMultiplier(device)
            let factor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, raw))
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = factor
                device.unlockForConfiguration()
                self.publishZoom(device)
            } catch { self.onError?("No se pudo ajustar el zoom.") }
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
            let value = min(device.maxExposureTargetBias, max(device.minExposureTargetBias, bias))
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
            let x = self.position == .front ? 1 - point.x : point.x
            let sensor = CGPoint(x: min(1, max(0, point.y)), y: min(1, max(0, 1-x)))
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
                    if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                    if connection.isVideoMirroringSupported {
                        connection.automaticallyAdjustsVideoMirroring = false
                        connection.isVideoMirrored = self.position == .front
                    }
                }
                self.session.commitConfiguration()
                configured = true
                self.recordingMode = mode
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
        onVideoStarted?()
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

    func capture() {
        queue.async {
            self.captureGeneration += 1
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
        let codec: AVVideoCodecType = photos.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: codec])
        settings.photoQualityPrioritization = .quality
        let requested = night ? AVCaptureDevice.FlashMode.off : flash.mode
        if photos.supportedFlashModes.contains(requested) { settings.flashMode = requested }
        else { settings.flashMode = .off }
        photos.capturePhoto(with: settings, delegate: self)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastFrame >= 1.0/12, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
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
            let result = PhotoFilter.grade(small, recipe: recipe, profile: adaptive ? profile : .fixed,
                                       textureScale: 0.6)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let image = MetalGrade.context.createCGImage(result, from: result.extent.integral,
                                                               format: .RGBA8, colorSpace: space) else { return }
            onFrame?(image)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        if let error { onCapture?(.failure(error)); return }
        guard let data = photo.fileDataRepresentation() else {
            onCapture?(.failure(PhotoFilter.Failure.encode)); return
        }
        onCapture?(.success(data))
    }
}

@MainActor private final class LiveCameraModel: ObservableObject {
    @Published var recording = false
    @Published var motionRisk = false
    @Published var capabilities = CaptureCapabilities()
    @Published var locked = false
    @Published var guidance: CompositionHint?
    @Published var frame: UIImage?
    @Published var error: String?
    @Published var capturing = false
    @Published var authorized = false
    @Published var zoom: CGFloat = 1
    @Published var minZoom: CGFloat = 1
    @Published var maxZoom: CGFloat = 1
    @Published var zoomChoices: [CGFloat] = [1]
    @Published var zoomQuality = ZoomQualityInfo()
    private let pipeline = CameraPipeline()

    init() {
        pipeline.onVideoStarted = { [weak self] in
            Task { @MainActor in self?.recording = true; self?.videoStarted?() }
        }
        pipeline.onVideoFinished = { [weak self] result in
            Task { @MainActor in
                self?.recording = false
                self?.videoFinished?(result)
            }
        }
        pipeline.onMotionRisk = { [weak self] risk in
            Task { @MainActor in self?.motionRisk = risk }
        }
        pipeline.onCapabilities = { [weak self] caps in
            Task { @MainActor in self?.capabilities = caps }
        }
        pipeline.onLock = { [weak self] locked in
            Task { @MainActor in self?.locked = locked }
        }
        pipeline.onGuidance = { [weak self] hint in
            Task { @MainActor in self?.guidance = hint }
        }
        pipeline.onFrame = { [weak self] image in
            Task { @MainActor in self?.frame = UIImage(cgImage: image) }
        }
        pipeline.onZoomQuality = { [weak self] quality in
            Task { @MainActor in self?.zoomQuality = quality }
        }
        pipeline.onZoom = { [weak self] zoom, minimum, maximum, choices in
            Task { @MainActor in
                self?.zoom = zoom
                self?.minZoom = minimum
                self?.maxZoom = maximum
                self?.zoomChoices = choices
            }
        }
        pipeline.onError = { [weak self] message in
            Task { @MainActor in self?.error = message; self?.capturing = false }
        }
        pipeline.onCapture = { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.capturing = false
                self.captureResult?(result)
            }
        }
    }

    var captureResult: ((Result<Data, Error>) -> Void)?
    var videoStarted: (() -> Void)?
    var videoFinished: ((Result<URL, Error>) -> Void)?
    func startVideo(_ mode: VideoAudioMode) { pipeline.startVideo(mode: mode) }
    func stopVideo() { pipeline.stopVideo() }

    func start(recipe: EditRecipe, adaptive: Bool) async {
        let allowed: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: allowed = true
        case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
        default: allowed = false
        }
        guard !Task.isCancelled else { return }
        authorized = allowed
        guard allowed else { error = "Activa Cámara en Ajustes para usar la vista en vivo."; return }
        pipeline.update(recipe, adaptive: adaptive)
        pipeline.start()
    }
    func update(_ recipe: EditRecipe, adaptive: Bool) { pipeline.update(recipe, adaptive: adaptive) }
    func setSharpnessEnabled(_ enabled: Bool) { pipeline.setSharpnessEnabled(enabled) }
    func setGuide(enabled: Bool, zoomSuggestions: Bool) {
        if !enabled { guidance = nil }
        pipeline.setGuide(enabled: enabled, zoomSuggestions: zoomSuggestions)
    }
    func stop() { pipeline.stop() }
    func switchCamera() { pipeline.switchCamera() }
    func setZoom(_ value: CGFloat) {
        let clamped = min(maxZoom, max(minZoom, value))
        zoom = clamped
        pipeline.zoom(to: clamped)
    }
    func focus(_ point: CGPoint) { pipeline.focus(at: point) }
    func lockFocus() { pipeline.lockFocus() }
    func exposure(_ bias: Float) { pipeline.exposure(bias) }
    func captureOptions(flash: CameraFlash, night: Bool) { pipeline.setCaptureOptions(flash: flash, night: night) }
    func capture() {
        guard frame != nil, !capturing else { return }
        capturing = true
        pipeline.capture()
    }
}

private struct PendingSharpnessPhoto: Identifiable {
    let id = UUID()
    let data: Data
    let recipe: EditRecipe
    let thumbnail: CGImage?
}

struct LiveCameraView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = LiveCameraModel()
    @State private var recipe: EditRecipe
    @AppStorage("cameraGridEnabled") private var gridEnabled = true
    @AppStorage("cameraLevelEnabled") private var levelEnabled = true
    @AppStorage("compositionGuideEnabled") private var guideEnabled = false
    @AppStorage("captureSharpnessEnabled") private var sharpnessEnabled = true
    @AppStorage("compositionZoomSuggestions") private var zoomSuggestions = true
    @State private var showAssistantSettings = false
    @State private var showZoomHelp = false
    @State private var pinchStart: CGFloat?
    @State private var focusPoint: CGPoint?
    @State private var focusTask: Task<Void, Never>?
    @State private var holdTask: Task<Void, Never>?
    @State private var countdownTask: Task<Void, Never>?
    @State private var touchStart: CGPoint?
    @State private var touchBias: Double = 0
    @State private var bias: Double = 0
    @State private var flash: CameraFlash = .auto
    @State private var night = false
    @State private var timer = 0
    @State private var countdown: Int?
    @State private var captureError: String?
    @State private var reviewTask: Task<Void, Never>?
    @State private var reviewing = false
    @State private var review: PendingSharpnessPhoto?
    @State private var previous: PendingSharpnessPhoto?
    @State private var captureRecipe: EditRecipe?
    @State private var confirmClose = false
    @State private var showVideoModes = false
    @State private var showMusicSources = false
    @State private var showLibrary = false
    @State private var showFiles = false
    @State private var pendingVideoMode: VideoAudioMode = .music
    @State private var selectedMusic: URL?
    @State private var musicPlayer: AVPlayer?
    @State private var videoBusy = false
    @State private var videoMessage: String?
    let adaptive: Bool
    let onPhoto: (Data, EditRecipe) -> Void

    init(recipe: EditRecipe, adaptive: Bool, onPhoto: @escaping (Data, EditRecipe) -> Void) {
        _recipe = State(initialValue: recipe)
        self.adaptive = adaptive
        self.onPhoto = onPhoto
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 12) {
                    HStack {
                        Button {
                            if previous != nil { confirmClose = true } else { dismiss() }
                        } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                        }.disabled(model.recording || videoBusy).accessibilityLabel("Cerrar cámara")
                        Spacer()
                        Text("Cámara").font(.headline)
                        Spacer()
                        Button { gridEnabled.toggle() } label: {
                            Image(systemName: gridEnabled ? "grid" : "grid.circle")
                                .frame(width: 44, height: 44)
                                .foregroundStyle(gridEnabled ? .yellow : .white)
                        }
                        .accessibilityLabel(gridEnabled ? "Ocultar cuadrícula" : "Mostrar cuadrícula")
                        .accessibilityAddTraits(gridEnabled ? .isSelected : [])
                        Button { levelEnabled.toggle() } label: {
                            Image(systemName: "gyroscope").frame(width: 44, height: 44)
                                .foregroundStyle(levelEnabled ? .yellow : .white)
                        }
                        .accessibilityLabel(levelEnabled ? "Ocultar nivel" : "Mostrar nivel")
                        .accessibilityAddTraits(levelEnabled ? .isSelected : [])
                        Button { showAssistantSettings = true } label: {
                            Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                                .foregroundStyle(guideEnabled ? .yellow : .white)
                        }.accessibilityLabel("Configuración del asistente")
                        Button {
                            cancelCountdown()
                            bias = 0
                            model.switchCamera()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera").frame(width: 44, height: 44)
                        }.accessibilityLabel("Cambiar cámara")
                    }
                    .disabled(model.recording || videoBusy)
                    if let frame = model.frame {
                        cameraPreview(frame)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.06))
                            if let error = model.error {
                                VStack(spacing: 12) {
                                    Text(error).multilineTextAlignment(.center)
                                    Button("Abrir Ajustes") {
                                        if let url = URL(string: UIApplication.openSettingsURLString) {
                                            UIApplication.shared.open(url)
                                        }
                                    }
                                }.padding()
                            } else { ProgressView() }
                        }.frame(maxHeight: .infinity)
                    }
                    captureControls
                    if let previous {
                        Button("Usar foto anterior") { accept(previous) }
                            .font(.caption.weight(.semibold))
                    }
                    zoomControls
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(PhotoStyle.allCases) { style in
                                Button {
                                    recipe.lightroom = nil
                                    recipe.style = style
                                } label: {
                                    Text(style.name).font(.caption.weight(.medium))
                                        .padding(.horizontal, 12).frame(height: 36)
                                        .background(recipe.lightroom == nil && recipe.style == style ? .white.opacity(0.25) : .white.opacity(0.08),
                                                    in: Capsule())
                                }
                            }
                        }
                    }.scrollIndicators(.hidden)
                    HStack {
                        Text("Intensidad").font(.caption)
                        Slider(value: $recipe.intensity, in: 0...1)
                            .accessibilityLabel("Intensidad del filtro en vivo")
                        Text("\(Int(recipe.intensity * 100)) %").font(.caption.monospacedDigit())
                    }
                    HStack {
                        Text("Formato").font(.caption)
                        Spacer()
                        Picker("Formato", selection: $recipe.crop.ratio) {
                            ForEach(SocialRatio.allCases) { ratio in Text(ratio.title).tag(ratio) }
                        }.pickerStyle(.menu)
                    }
                    HStack(spacing: 24) {
                    Button {
                        if countdown != nil { cancelCountdown() } else { startCapture() }
                    } label: {
                        ZStack {
                            Circle().stroke(.white, lineWidth: 3).frame(width: 66, height: 66)
                            if let countdown { Text("\(countdown)").font(.title.bold()) }
                            else if model.capturing || reviewing { ProgressView() }
                            else { Circle().fill(.white).frame(width: 54, height: 54) }
                        }
                    }
                    .disabled(model.frame == nil || model.capturing || reviewing || model.recording || videoBusy)
                    .accessibilityLabel(countdown == nil ? "Tomar foto" : "Cancelar temporizador")
                    Button {
                        if model.recording { videoBusy = true; model.stopVideo() }
                        else { showVideoModes = true }
                    } label: {
                        Image(systemName: model.recording ? "stop.circle.fill" : "video.circle")
                            .font(.system(size: 36))
                            .foregroundStyle(model.recording ? Color.red : Color.white)
                            .frame(width: 48, height: 48)
                    }
                    .disabled(model.frame == nil || model.capturing || reviewing || videoBusy || countdown != nil)
                    .accessibilityLabel(model.recording ? "Detener video" : "Grabar video")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, max(8, geometry.safeAreaInsets.bottom / 2))
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(model.recording || videoBusy)
        .confirmationDialog("Audio del video", isPresented: $showVideoModes, titleVisibility: .visible) {
            Button("Solo micrófono") { beginVideo(.microphone, music: nil) }
            Button("Solo música") { pendingVideoMode = .music; showMusicSources = true }
            Button("Música + micrófono") { pendingVideoMode = .both; showMusicSources = true }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Elige el audio que quieres incluir en el archivo final.")
        }
        .confirmationDialog("Elegir música", isPresented: $showMusicSources, titleVisibility: .visible) {
            Button("Biblioteca del iPhone") {
                Task { @MainActor in
                    let status = await MPMediaLibrary.requestAuthorization()
                    if status == .authorized { showLibrary = true }
                    else { videoMessage = "Permite el acceso a la biblioteca o elige un archivo en Archivos." }
                }
            }
            Button("Archivos") { showFiles = true }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Las canciones protegidas no se pueden incorporar al video.")
        }
        .sheet(isPresented: $showLibrary) {
            MusicLibraryPicker { url in
                showLibrary = false
                if let url { beginVideo(pendingVideoMode, music: url) }
                else { videoMessage = "No se seleccionó una pista utilizable. Prueba con un archivo sin protección." }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result {
                do {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        .appendingPathExtension(url.pathExtension.isEmpty ? "m4a" : url.pathExtension)
                    try FileManager.default.copyItem(at: url, to: copy)
                    beginVideo(pendingVideoMode, music: copy)
                } catch { videoMessage = error.localizedDescription }
            }
        }
        .alert("Video", isPresented: Binding(get: { videoMessage != nil }, set: { if !$0 { videoMessage = nil } })) {
            Button("Aceptar", role: .cancel) { videoMessage = nil }
        } message: { Text(videoMessage ?? "") }
        .confirmationDialog("Tienes una foto anterior sin confirmar", isPresented: $confirmClose) {
            if let previous { Button("Usar foto anterior") { accept(previous) } }
            Button("Descartar y cerrar", role: .destructive) { dismiss() }
            Button("Cancelar", role: .cancel) {}
        }
        .sheet(item: $review) { photo in
            NavigationStack {
                VStack(spacing: 20) {
                    if let image = photo.thumbnail {
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                            .frame(maxHeight: 360)
                    }
                    Text("La foto podría estar movida")
                        .font(.headline)
                    Text("Revisa la imagen antes de decidir.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Repetir foto") {
                        previous = photo
                        review = nil
                    }.buttonStyle(.borderedProminent)
                    Button("Usar esta foto") { accept(photo) }
                }
                .padding()
            }
            .interactiveDismissDisabled()
        }
        .alert("No se pudo tomar la foto", isPresented: Binding(
            get: { captureError != nil }, set: { if !$0 { captureError = nil } })) {
            Button("Aceptar", role: .cancel) { captureError = nil }
        } message: { Text(captureError ?? "") }
        .onChange(of: model.capabilities.flash) { _, supported in
            if !supported.contains(flash) {
                flash = supported.contains(.auto) ? .auto : .off
            }
            model.captureOptions(flash: flash, night: night)
        }
        .onChange(of: model.capabilities.lowLightBoost) { _, available in
            if !available && night { night = false }
        }
        .onChange(of: flash) { _, _ in model.captureOptions(flash: flash, night: night) }
        .onChange(of: night) { _, enabled in
            if enabled { flash = .off }
            model.captureOptions(flash: flash, night: enabled)
        }
        .sheet(isPresented: $showAssistantSettings) { CameraAssistantSettingsView() }
        .onChange(of: sharpnessEnabled) { _, enabled in model.setSharpnessEnabled(enabled) }
        .onChange(of: guideEnabled) { _, _ in
            model.setGuide(enabled: guideEnabled, zoomSuggestions: zoomSuggestions)
        }
        .onChange(of: zoomSuggestions) { _, _ in
            model.setGuide(enabled: guideEnabled, zoomSuggestions: zoomSuggestions)
        }
        .task {
            model.setSharpnessEnabled(sharpnessEnabled)
            model.setGuide(enabled: guideEnabled, zoomSuggestions: zoomSuggestions)
            model.videoStarted = { videoBusy = false; musicPlayer?.play() }
            model.videoFinished = { result in finishVideo(result) }
            model.captureResult = { result in
                switch result {
                case .success(let data): reviewCapture(data)
                case .failure(let error): captureError = error.localizedDescription
                }
            }
            await model.start(recipe: recipe, adaptive: adaptive)
        }
        .onChange(of: recipe) { _, value in model.update(value, adaptive: adaptive) }
        .onDisappear {
            focusTask?.cancel()
            holdTask?.cancel()
            reviewTask?.cancel()
            musicPlayer?.pause()
            if model.recording { model.stopVideo() }
            cancelCountdown()
            model.stop()
        }
    }

    private var captureControls: some View {
        HStack(spacing: 20) {
            Menu {
                ForEach(model.capabilities.flash, id: \.self) { value in
                    Button {
                        flash = value
                        if value != .off { night = false }
                    } label: {
                        if flash == value { Label(value.title, systemImage: "checkmark") }
                        else { Text(value.title) }
                    }
                }
            } label: {
                Image(systemName: flash.symbol).frame(width: 44, height: 44)
            }
            .disabled(model.capabilities.flash.count < 2)
            .accessibilityLabel("Flash: \(flash.title)")
            Button { night.toggle() } label: {
                Image(systemName: night ? "moon.stars.fill" : "moon.stars")
                    .foregroundStyle(night ? Color.yellow : Color.white)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(night ? "Desactivar modo nocturno" : "Activar modo nocturno")
            Menu {
                ForEach([0, 3, 10], id: \.self) { seconds in
                    Button { timer = seconds } label: {
                        if timer == seconds { Label(seconds == 0 ? "Apagado" : "\(seconds) segundos", systemImage: "checkmark") }
                        else { Text(seconds == 0 ? "Apagado" : "\(seconds) segundos") }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "timer")
                    if timer > 0 { Text("\(timer)s").font(.caption.monospacedDigit()) }
                }.frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(timer == 0 ? "Temporizador apagado" : "Temporizador de \(timer) segundos")
            Spacer()
            Text(model.capabilities.heif ? "HEIF" : "JPEG")
                .font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
        }
    }

    private func beginVideo(_ mode: VideoAudioMode, music: URL?) {
        guard !videoBusy, !model.recording else { return }
        videoBusy = true
        Task { @MainActor in
            if mode.usesMicrophone {
                let allowed = await AVAudioApplication.requestRecordPermission()
                guard allowed else {
                    videoBusy = false
                    videoMessage = "Activa el permiso del micrófono en Ajustes para grabar sonido."
                    return
                }
            }
            if mode.usesMusic {
                guard let music else { videoBusy = false; return }
                do {
                    let asset = AVURLAsset(url: music)
                    guard try await !asset.load(.hasProtectedContent),
                          try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
                        throw VideoAudioExporter.Failure.unavailable
                    }
                    selectedMusic = music
                    musicPlayer = AVPlayer(url: music)
                    musicPlayer?.volume = mode == .both ? 0.35 : 1
                } catch {
                    videoBusy = false
                    videoMessage = error.localizedDescription
                    return
                }
            } else { selectedMusic = nil; musicPlayer = nil }
            pendingVideoMode = mode
            model.startVideo(mode)
        }
    }

    private func finishVideo(_ result: Result<URL, Error>) {
        musicPlayer?.pause()
        musicPlayer = nil
        videoBusy = true
        let music = selectedMusic
        let mode = pendingVideoMode
        Task { @MainActor in
            defer { videoBusy = false; selectedMusic = nil }
            do {
                let raw = try result.get()
                let output = try await VideoAudioExporter.export(video: raw, music: music, mode: mode)
                try await VideoAudioExporter.save(output)
                try? FileManager.default.removeItem(at: raw)
                if output != raw { try? FileManager.default.removeItem(at: output) }
                videoMessage = "Video guardado en la fototeca."
            } catch { videoMessage = error.localizedDescription }
        }
    }

    private func startCapture() {
        guard countdown == nil, !model.capturing, !reviewing else { return }
        captureRecipe = recipe
        guard timer > 0 else { model.capture(); return }
        let duration = timer
        countdown = duration
        countdownTask = Task { @MainActor in
            for remaining in stride(from: duration, through: 1, by: -1) {
                guard !Task.isCancelled else { return }
                countdown = remaining
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled else { return }
            countdown = nil
            countdownTask = nil
            model.capture()
        }
    }

    private func accept(_ photo: PendingSharpnessPhoto) {
        review = nil
        previous = nil
        onPhoto(photo.data, photo.recipe)
        dismiss()
    }

    private func reviewCapture(_ data: Data) {
        let capturedRecipe = captureRecipe ?? recipe
        guard sharpnessEnabled else {
            accept(PendingSharpnessPhoto(data: data, recipe: capturedRecipe, thumbnail: nil))
            return
        }
        reviewing = true
        reviewTask = Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                CaptureSharpness.review(data)
            }.value
            guard !Task.isCancelled else { return }
            reviewing = false
            let photo = PendingSharpnessPhoto(data: data, recipe: capturedRecipe, thumbnail: result.1)
            if result.0.verdict == .likelyBlurred { review = photo }
            else { accept(photo) }
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    private func zoomTitle(_ value: CGFloat) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))×" : String(format: "%.1f×", rounded)
    }

    private var zoomControls: some View {
        VStack(spacing: 5) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(model.zoomChoices, id: \.self) { value in
                        let selected = abs(model.zoom - value) < 0.05
                        let quality = model.zoomQuality.quality(at: value)
                        Button { model.setZoom(value) } label: {
                            Text(zoomTitle(value))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(selected ? .black : .white)
                                .frame(minWidth: 40, minHeight: 40)
                                .background(selected ? .yellow : .white.opacity(0.14), in: Circle())
                                .overlay(alignment: .bottomTrailing) {
                                    if quality == .digital {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.orange)
                                            .background(.black, in: Circle())
                                    }
                                }
                        }
                        .accessibilityLabel("Zoom \(zoomTitle(value)), \(quality.title)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    if !model.zoomChoices.contains(where: { abs($0-model.zoom) < 0.05 }) {
                        Text(zoomTitle(model.zoom))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.yellow)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            let quality = model.zoomQuality.quality(at: model.zoom)
            Button { showZoomHelp = true } label: {
                Label(quality.title, systemImage: quality.symbol)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(quality == .digital ? Color.orange : Color.white.opacity(0.75))
            }
            .accessibilityHint("Explica cómo se estima la calidad del zoom")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom")
        .alert("Calidad del zoom", isPresented: $showZoomHelp) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text("Los puntos nativos y el límite de ampliación se estiman con el formato activo de la cámara. Un aumento digital puede perder detalle. La lente elegida y el procesamiento final dependen de la luz, la distancia y el dispositivo.")
        }
    }

    private func cameraPreview(_ frame: UIImage) -> some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / max(1, frame.size.width),
                            geo.size.height / max(1, frame.size.height))
            let size = CGSize(width: frame.size.width * scale, height: frame.size.height * scale)
            ZStack {
                Image(uiImage: frame).resizable().scaledToFit()
                if gridEnabled {
                    Path { path in
                        for fraction in [CGFloat(1.0/3), CGFloat(2.0/3)] {
                            path.move(to: CGPoint(x: size.width*fraction, y: 0))
                            path.addLine(to: CGPoint(x: size.width*fraction, y: size.height))
                            path.move(to: CGPoint(x: 0, y: size.height*fraction))
                            path.addLine(to: CGPoint(x: size.width, y: size.height*fraction))
                        }
                    }
                    .stroke(.white.opacity(0.55), lineWidth: 0.75)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                if levelEnabled {
                    CameraLevelOverlay()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
                if let point = focusPoint {
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(.yellow, lineWidth: 1.5)
                        .frame(width: 62, height: 62)
                        .position(point)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .top) {
                if guideEnabled, let hint = model.guidance {
                    CompositionGuideBadge(hint: hint, allowZoom: zoomSuggestions) { value in
                        model.setZoom(value)
                    }
                    .padding(.top, 12)
                }
            }
            .overlay(alignment: .bottom) {
                if model.motionRisk && focusPoint == nil {
                    Label("Mantén el teléfono firme", systemImage: "hand.raised")
                        .font(.caption.weight(.medium))
                        .padding(9)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(.bottom, 12)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
            .gesture(MagnificationGesture().onChanged { magnification in
                if pinchStart == nil { pinchStart = model.zoom }
                model.setZoom((pinchStart ?? model.zoom) * magnification)
            }.onEnded { _ in pinchStart = nil })
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard size.width > 0, size.height > 0 else { return }
                    if touchStart == nil {
                        let point = value.startLocation
                        touchStart = point
                        touchBias = bias
                        focusPoint = point
                        focusTask?.cancel()
                        holdTask?.cancel()
                        model.focus(CGPoint(x: point.x/size.width, y: point.y/size.height))
                        if model.capabilities.canLock {
                            holdTask = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(0.7))
                                if !Task.isCancelled { model.lockFocus() }
                            }
                        }
                    }
                    let distance = hypot(value.translation.width, value.translation.height)
                    if distance > 10 { holdTask?.cancel() }
                    if abs(value.translation.height) > 8 {
                        let proposed = touchBias - Double(value.translation.height / 90)
                        bias = min(Double(model.capabilities.maxBias), max(Double(model.capabilities.minBias), proposed))
                        model.exposure(Float(bias))
                    }
                }
                .onEnded { _ in
                    touchStart = nil
                    holdTask?.cancel()
                    focusTask?.cancel()
                    focusTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(3))
                        if !Task.isCancelled && !model.locked { focusPoint = nil }
                    }
                })
            .overlay(alignment: .bottom) {
                if focusPoint != nil || model.locked {
                    VStack(spacing: 4) {
                        if model.locked { Text("AE/AF bloqueado").font(.caption.weight(.semibold)) }
                        if model.capabilities.maxBias > model.capabilities.minBias {
                            HStack {
                                Image(systemName: "sun.min")
                                Slider(value: Binding(get: { bias }, set: {
                                    bias = $0
                                    model.exposure(Float($0))
                                }), in: Double(model.capabilities.minBias)...Double(model.capabilities.maxBias))
                                Text(String(format: "%+.1f EV", bias)).font(.caption.monospacedDigit())
                            }
                            .accessibilityLabel("Compensación de exposición")
                        }
                    }
                    .padding(10)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    .padding(8)
                }
            }
            .position(x: geo.size.width/2, y: geo.size.height/2)
        }
    }
}


// Motion updates are scoped to the level overlay while the camera is visible.
@MainActor private final class CameraLevelMotion: ObservableObject {
    @Published var angle: Double = 0
    @Published var flat = false
    @Published var bubble = CGPoint.zero
    @Published var available = true
    private let motion = CMMotionManager()

    func start() {
        guard motion.isDeviceMotionAvailable else { available = false; return }
        guard !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 20.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
            guard let gravity = sample?.gravity else { return }
            Task { @MainActor in self?.update(gravity) }
        }
    }

    private func update(_ gravity: CMAcceleration) {
        let orientation = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.interfaceOrientation
        var x = gravity.x, y = -gravity.y
        switch orientation {
        case .landscapeLeft: (x, y) = (-gravity.y, -gravity.x)
        case .landscapeRight: (x, y) = (gravity.y, gravity.x)
        case .portraitUpsideDown: (x, y) = (-gravity.x, gravity.y)
        default: break
        }
        let isFlat = abs(gravity.z) > (flat ? 0.80 : 0.86)
        var degrees = -atan2(x, y) * 180 / .pi
        // A horizon line is equivalent after a half turn.
        while degrees > 90 { degrees -= 180 }
        while degrees < -90 { degrees += 180 }
        if flat != isFlat { flat = isFlat }
        if abs(degrees - angle) >= 0.25 && !isFlat { angle = degrees }
        let next = CGPoint(x: x, y: y)
        if abs(next.x - bubble.x) > 0.005 || abs(next.y - bubble.y) > 0.005 { bubble = next }
    }

    func stop() { motion.stopDeviceMotionUpdates() }
}

private struct CameraLevelOverlay: View {
    @StateObject private var motion = CameraLevelMotion()
    @Environment(\.scenePhase) private var phase

    private var isLevel: Bool {
        motion.flat ? hypot(motion.bubble.x, motion.bubble.y) < 0.035 : abs(motion.angle) < 2
    }

    private func crosshair(_ color: Color) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 10))
            path.addLine(to: CGPoint(x: 20, y: 10))
            path.move(to: CGPoint(x: 10, y: 0))
            path.addLine(to: CGPoint(x: 10, y: 20))
        }
        .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        .frame(width: 20, height: 20)
    }

    var body: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                if motion.available && motion.flat {
                    // Two crosses coincide when the phone is parallel to the ground.
                    crosshair(.white.opacity(0.85))
                    crosshair(isLevel ? .yellow : .white)
                        .offset(x: motion.bubble.x * 65, y: motion.bubble.y * 65)
                } else if motion.available && abs(motion.angle) < 25 {
                    // The fixed reference stays horizontal while the horizon follows gravity.
                    HStack(spacing: 32) {
                        Capsule().fill(.white.opacity(0.55)).frame(width: 22, height: 1)
                        Capsule().fill(.white.opacity(0.55)).frame(width: 22, height: 1)
                    }
                    HStack(spacing: 24) {
                        Capsule().fill(isLevel ? .yellow : .white).frame(width: 35, height: 2)
                        Capsule().fill(isLevel ? .yellow : .white).frame(width: 35, height: 2)
                    }
                    .rotationEffect(.degrees(motion.angle))
                }
            }
            .shadow(color: .black.opacity(0.65), radius: 2, x: 0, y: 1)
            .position(center)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Nivel de cámara")
        .accessibilityValue(isLevel ? "Nivelado" : motion.flat ? "Vista desde arriba" : "\(Int(abs(motion.angle).rounded())) grados")
        .onAppear { if phase == .active { motion.start() } }
        .onDisappear { motion.stop() }
        .onChange(of: phase) { _, next in
            if next == .active { motion.start() } else { motion.stop() }
        }
    }
}
