import SwiftUI
import UIKit

/// Live preview, overlays and touch gestures. Capture ownership stays in CameraViewModel.
struct CameraPreviewView: View {
    let frame: UIImage
    @ObservedObject var model: CameraViewModel
    let gridEnabled: Bool
    let levelEnabled: Bool
    let guideEnabled: Bool
    let zoomSuggestions: Bool
    let lightEnabled: Bool
    let showZoom: Bool
    @Binding var bias: Double
    let onPrevious: (() -> Void)?
    @State private var pinchStart: CGFloat?
    @State private var focusPoint: CGPoint?
    @State private var focusTask: Task<Void, Never>?
    @State private var holdTask: Task<Void, Never>?
    @State private var touchStart: CGPoint?
    @State private var touchBias: Double = 0

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let scale = max(size.width / max(1, frame.size.width),
                            size.height / max(1, frame.size.height))
            let imageSize = CGSize(width: frame.size.width * scale, height: frame.size.height * scale)
            ZStack {
                Image(uiImage: frame).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height).clipped()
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
            .overlay(alignment: .topLeading) {
                if let onPrevious {
                    Button("Usar foto anterior", action: onPrevious)
                        .font(.caption.weight(.semibold))
                        .padding(8)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(8)
                }
            }
            .overlay(alignment: .top) {
                if guideEnabled, let hint = model.guidance {
                    CompositionGuideBadge(hint: hint, allowZoom: zoomSuggestions) { value in
                        model.setZoom(value)
                    }
                    .padding(.top, 12)
                }
            }
            .overlay(alignment: .bottom) {
                if focusPoint == nil {
                    VStack(spacing: 4) {
                        if model.darkFace && lightEnabled {
                            Label("Busca luz frente al rostro", systemImage: "sun.max")
                        }
                        if model.motionRisk {
                            Label("Mantén el teléfono firme", systemImage: "hand.raised")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .padding(9)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.bottom, 12)
                    .opacity(model.darkFace && lightEnabled || model.motionRisk ? 1 : 0)
                    .allowsHitTesting(false)
                }
            }
            .clipped()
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
                        let x = (point.x + (imageSize.width - size.width) / 2) / max(1, imageSize.width)
                        let y = (point.y + (imageSize.height - size.height) / 2) / max(1, imageSize.height)
                        model.focus(CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y))))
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
            .overlay(alignment: .bottom) {
                if showZoom && focusPoint == nil && !model.locked {
                    CameraZoomControls(model: model).padding(.bottom, 14)
                }
            }
            .position(x: geo.size.width/2, y: geo.size.height/2)
        }
        .onDisappear {
            focusTask?.cancel()
            holdTask?.cancel()
        }
    }
}
