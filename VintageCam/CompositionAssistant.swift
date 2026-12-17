import AVFoundation
import CoreImage
import SwiftUI
import Vision

enum CompositionHint: Equatable, Sendable {
    case moveLeft, moveRight, aimUp, aimDown, zoom(CGFloat), balanced

    var message: String {
        switch self {
        case .moveLeft: return "Encuadra un poco a la izquierda"
        case .moveRight: return "Encuadra un poco a la derecha"
        case .aimUp: return "Apunta un poco más arriba"
        case .aimDown: return "Apunta un poco más abajo"
        case .zoom(let value): return "Prueba el zoom \(ZoomFormatting.label(value))"
        case .balanced: return "Encuadre equilibrado"
        }
    }

    var symbol: String {
        switch self {
        case .moveLeft: return "arrow.left"
        case .moveRight: return "arrow.right"
        case .aimUp: return "arrow.up"
        case .aimDown: return "arrow.down"
        case .zoom: return "plus.magnifyingglass"
        case .balanced: return "checkmark"
        }
    }
}

// Vision uses a bottom-left origin. The camera preview uses a top-left origin.
enum CompositionRules {
    static func hint(bounds: CGRect, isFace: Bool, faceCount: Int,
                     zoom: CGFloat, choices: [CGFloat]) -> CompositionHint {
        let x = bounds.midX
        let y = 1 - bounds.midY
        // Large subjects near an edge need space before any zoom suggestion.
        if isFace && faceCount > 1 {
            if bounds.minX < 0.06 { return .moveLeft }
            if bounds.maxX > 0.94 { return .moveRight }
        }
        if x < 0.30 { return .moveLeft }
        if x > 0.70 { return .moveRight }
        if isFace {
            if bounds.maxY > 0.94 { return .aimUp }
            if y > 0.62 { return .aimDown }
            if faceCount == 1 {
                let height = bounds.height
                // Only suggest a supported, discrete zoom; never change it silently.
                if height < 0.19,
                   let next = choices.filter({ $0 > zoom * 1.25 && $0 <= zoom * 2.1 }).min() {
                    return .zoom(next)
                }
                if height > 0.58,
                   let wider = choices.filter({ $0 < zoom * 0.8 && $0 >= 1 }).max() {
                    return .zoom(wider)
                }
            }
        } else {
            if y < 0.23 { return .aimUp }
            if y > 0.77 { return .aimDown }
        }
        return .balanced
    }
}

// At most one Vision request is in flight. Frames are discarded under load.
final class CompositionAnalyzer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.vintagecam.composition", qos: .utility)
    private let slot = DispatchSemaphore(value: 1)
    private var previous: CompositionHint?
    private var repetitions = 0

    func submit(_ image: CIImage, zoom: CGFloat, choices: [CGFloat],
                completion: @escaping @Sendable (CompositionHint?) -> Void) {
        guard slot.wait(timeout: .now()) == .success else { return }
        queue.async {
            defer { self.slot.signal() }
            autoreleasepool {
                let faceRequest = VNDetectFaceRectanglesRequest()
                let handler = VNImageRequestHandler(ciImage: image, orientation: .up)
                do {
                    try handler.perform([faceRequest])
                    let faces = (faceRequest.results ?? []).filter { $0.confidence >= 0.6 }
                    let candidate: CompositionHint?
                    if let first = faces.first {
                        let bounds = faces.dropFirst().reduce(first.boundingBox) { $0.union($1.boundingBox) }
                        candidate = CompositionRules.hint(bounds: bounds, isFace: true,
                            faceCount: faces.count, zoom: zoom, choices: choices)
                    } else {
                        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
                        try handler.perform([saliency])
                        if let objects = saliency.results?.first?.salientObjects,
                           let object = objects.max(by: { $0.confidence < $1.confidence }),
                           object.confidence >= 0.5 {
                            candidate = CompositionRules.hint(bounds: object.boundingBox, isFace: false,
                                faceCount: 0, zoom: zoom, choices: choices)
                        } else { candidate = nil }
                    }
                    if candidate == self.previous { self.repetitions += 1 }
                    else { self.previous = candidate; self.repetitions = 1 }
                    if self.repetitions >= 2 { completion(candidate) }
                } catch {
                    self.previous = nil
                    self.repetitions = 0
                    completion(nil)
                }
            }
        }
    }
}

struct CameraAssistantSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("compositionGuideEnabled") private var guide = false
    @AppStorage("compositionZoomSuggestions") private var zoom = true
    @AppStorage("captureSharpnessEnabled") private var sharpness = true
    @AppStorage("faceLightGuideEnabled") private var lighting = true
    @AppStorage("eyeCheckEnabled") private var eyes = true
    @AppStorage("smartBurstEnabled") private var burst = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Guía de composición", isOn: $guide)
                    Toggle("Sugerencias de zoom", isOn: $zoom).disabled(!guide)
                } footer: {
                    Text("La guía analiza la vista previa en el dispositivo. Las sugerencias de zoom se aplican solo si las tocas.")
                }
                Section {
                    Toggle("Guía de iluminación", isOn: $lighting)
                    Toggle("Avisar de ojos cerrados", isOn: $eyes)
                    Toggle("Ráfaga inteligente", isOn: $burst)
                } footer: {
                    Text("La ráfaga toma tres fotos sin flash y selecciona la mejor estimación de nitidez y ojos abiertos.")
                }
                Section {
                    Toggle("Avisar de fotos movidas", isOn: $sharpness)
                } footer: {
                    Text("Advierte del movimiento y permite revisar una captura si parece desenfocada.")
                }
            }
            .navigationTitle("Asistente de cámara")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
    }
}

struct CompositionGuideBadge: View {
    let hint: CompositionHint
    let allowZoom: Bool
    let applyZoom: (CGFloat) -> Void

    var body: some View {
        Group {
            if case .zoom(let value) = hint, allowZoom {
                Button { applyZoom(value) } label: {
                    Label(hint.message, systemImage: hint.symbol)
                }
                .accessibilityHint("Aplica el zoom sugerido")
            } else {
                Label(hint.message, systemImage: hint.symbol)
                    .allowsHitTesting(false)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(hint == .balanced ? Color.green : Color.white)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(.black.opacity(0.65), in: Capsule())
    }
}
