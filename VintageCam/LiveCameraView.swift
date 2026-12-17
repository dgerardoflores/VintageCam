import AVFoundation
import CoreImage
import SwiftUI
import UIKit

// La sesión, los fotogramas y la configuración se gestionan en una cola dedicada.
private final class CameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                    AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.vintagecam.camera")
    private let session = AVCaptureSession()
    private let video = AVCaptureVideoDataOutput()
    private let photos = AVCapturePhotoOutput()
    private var input: AVCaptureDeviceInput?
    private var recipe = EditRecipe()
    private var profile = AdaptiveProfile.fixed
    private var lastFrame: CFTimeInterval = 0
    private var lastAnalysis: CFTimeInterval = 0
    private var adaptive = true
    private var position: AVCaptureDevice.Position = .back
    var onFrame: (@Sendable (CGImage) -> Void)?
    var onCapture: (@Sendable (Result<Data, Error>) -> Void)?
    var onError: (@Sendable (String) -> Void)?

    func update(_ recipe: EditRecipe, adaptive: Bool) {
        queue.async {
            self.recipe = recipe
            self.adaptive = adaptive
            self.lastAnalysis = 0
        }
    }

    func start() {
        queue.async {
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                self.onError?("Permite el acceso a la cámara en Ajustes.")
                return
            }
            if self.input == nil { self.configure(position: self.position) }
            if self.input != nil && !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.lastFrame = 0
        }
    }

    private func configure(position: AVCaptureDevice.Position) {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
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
        for output in [video as AVCaptureOutput, photos as AVCaptureOutput] {
            if let connection = output.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = position == .front
                }
            }
        }
        lastAnalysis = 0
    }

    func switchCamera() {
        queue.async { self.configure(position: self.position == .back ? .front : .back) }
    }

    func capture() {
        queue.async {
            guard self.session.isRunning, self.session.outputs.contains(self.photos) else {
                self.onError?("La cámara todavía no está lista.")
                return
            }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            self.photos.capturePhoto(with: settings, delegate: self)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastFrame >= 1.0/12, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now
        autoreleasepool {
            let source = CIImage(cvPixelBuffer: buffer)
            let framed = recipe.crop.apply(to: source)
            let scale = min(1, 800 / max(framed.extent.width, framed.extent.height))
            let small = framed.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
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
    @Published var frame: UIImage?
    @Published var error: String?
    @Published var capturing = false
    @Published var authorized = false
    private let pipeline = CameraPipeline()

    init() {
        pipeline.onFrame = { [weak self] image in
            Task { @MainActor in self?.frame = UIImage(cgImage: image) }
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
    func stop() { pipeline.stop() }
    func switchCamera() { pipeline.switchCamera() }
    func capture() {
        guard frame != nil, !capturing else { return }
        capturing = true
        pipeline.capture()
    }
}

struct LiveCameraView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = LiveCameraModel()
    @State private var recipe: EditRecipe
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
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                        }.accessibilityLabel("Cerrar cámara")
                        Spacer()
                        Text("Cámara").font(.headline)
                        Spacer()
                        Button { model.switchCamera() } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera").frame(width: 44, height: 44)
                        }.accessibilityLabel("Cambiar cámara")
                    }
                    if let frame = model.frame {
                        Image(uiImage: frame).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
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
                    Button { model.capture() } label: {
                        ZStack {
                            Circle().stroke(.white, lineWidth: 3).frame(width: 66, height: 66)
                            if model.capturing { ProgressView() }
                            else { Circle().fill(.white).frame(width: 54, height: 54) }
                        }
                    }
                    .disabled(model.frame == nil || model.capturing)
                    .accessibilityLabel("Tomar foto")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, max(8, geometry.safeAreaInsets.bottom / 2))
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .task {
            model.captureResult = { result in
                switch result {
                case .success(let data): onPhoto(data, recipe); dismiss()
                case .failure(let error): model.error = error.localizedDescription
                }
            }
            await model.start(recipe: recipe, adaptive: adaptive)
        }
        .onChange(of: recipe) { _, value in model.update(value, adaptive: adaptive) }
        .onDisappear { model.stop() }
    }
}
