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

struct CaptureCapabilities: Sendable {
    var heif = false
    var flash: [CameraFlash] = [.off]
    var minBias: Float = 0
    var maxBias: Float = 0
    var canLock = false
    var lowLightBoost = false
}
