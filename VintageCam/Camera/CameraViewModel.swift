import AVFoundation
import SwiftUI
import UIKit
import SwiftUI

@MainActor final class CameraViewModel: ObservableObject {
    @Published var recording = false
    @Published var lastFlashResolved: Bool?
    @Published var darkFace = false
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
        pipeline.onFlashResolved = { [weak self] used in
            Task { @MainActor in self?.lastFlashResolved = used }
        }
        pipeline.onVideoStarted = { [weak self] profile in
            Task { @MainActor in self?.recording = true; self?.videoStarted?(profile) }
        }
        pipeline.onVideoFinished = { [weak self] result in
            Task { @MainActor in
                self?.recording = false
                self?.videoFinished?(result)
            }
        }
        pipeline.onFaceLight = { [weak self] dark in
            Task { @MainActor in self?.darkFace = dark }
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

    var captureResult: ((Result<[Data], Error>) -> Void)?
    var videoStarted: ((AdaptiveProfile) -> Void)?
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
    func setLightEnabled(_ enabled: Bool) {
        if !enabled { darkFace = false }
        pipeline.setLightEnabled(enabled)
    }
    func setSharpnessEnabled(_ enabled: Bool) { pipeline.setSharpnessEnabled(enabled) }
    func setGuide(enabled: Bool, zoomSuggestions: Bool) {
        if !enabled { guidance = nil }
        pipeline.setGuide(enabled: enabled, zoomSuggestions: zoomSuggestions)
    }
    func stop() { pipeline.stop() }
    func switchCamera() { pipeline.switchCamera() }
    func setVideoZoomLimit(_ enabled: Bool) { pipeline.setVideoZoomLimit(enabled) }
    func setZoom(_ value: CGFloat) {
        guard value.isFinite else { return }
        let clamped = min(maxZoom, max(minZoom, value))
        zoom = clamped
        pipeline.zoom(to: clamped)
    }
    func focus(_ point: CGPoint) { pipeline.focus(at: point) }
    func lockFocus() { pipeline.lockFocus() }
    func exposure(_ bias: Float) { pipeline.exposure(bias) }
    func captureOptions(flash: CameraFlash, night: Bool) { pipeline.setCaptureOptions(flash: flash, night: night) }
    func capture(burst: Bool) {
        guard frame != nil, !capturing else { return }
        capturing = true
        pipeline.capture(burst: burst)
    }
}
