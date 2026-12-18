import AVFoundation
import Foundation

enum CameraFlash: String, CaseIterable, Sendable {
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

enum ZoomQuality: Equatable, Sendable {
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

struct ZoomQualityInfo: Equatable, Sendable {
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

/// Displayed zoom limits match the iPhone 16 camera's published digital limits.
enum CameraZoomPolicy {
    static func maximum(hardware: CGFloat, video: Bool) -> CGFloat {
        min(hardware, video ? 6 : 10)
    }
}

enum CameraCapturePolicy {
    static func flash(_ requested: CameraFlash, night: Bool, burst: Bool,
                      supported: [CameraFlash]) -> CameraFlash {
        guard !night, !burst, supported.contains(requested) else { return .off }
        return requested
    }

    static func sensorPoint(_ point: CGPoint, front: Bool) -> CGPoint {
        func unit(_ value: CGFloat) -> CGFloat { value.isFinite ? min(1, max(0, value)) : 0.5 }
        let x = unit(point.x)
        return CGPoint(x: unit(point.y), y: unit(1 - (front ? 1 - x : x)))
    }

    static func exposure(_ value: Float, minimum: Float, maximum: Float) -> Float {
        guard minimum <= maximum else { return 0 }
        return min(maximum, max(minimum, value.isFinite ? value : 0))
    }
}

enum CameraCountdown {
    static let choices = [0, 3, 10]

    @MainActor static func run(seconds: Int, tick: (Int) -> Void,
                               sleep: () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }) async -> Bool {
        guard choices.contains(seconds), !Task.isCancelled else { return false }
        if seconds == 0 { return true }
        for remaining in stride(from: seconds, through: 1, by: -1) {
            guard !Task.isCancelled else { return false }
            tick(remaining)
            do { try await sleep() } catch { return false }
        }
        return !Task.isCancelled
    }
}

struct CaptureCapabilities: Sendable {
    var heif = false
    var flash: [CameraFlash] = [.off]
    var minBias: Float = 0
    var maxBias: Float = 0
    var canLock = false
    var lowLightBoost = false
}
