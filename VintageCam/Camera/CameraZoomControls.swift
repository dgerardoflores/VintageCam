import SwiftUI

struct CameraZoomControls: View {
    @ObservedObject var model: CameraViewModel
    @State private var showZoomHelp = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(model.zoomChoices, id: \.self) { value in
                let selected = abs(model.zoom - value) < 0.05
                Button { model.setZoom(value) } label: {
                    Text(selected ? ZoomFormatting.label(value) : ZoomFormatting.label(value).replacingOccurrences(of: "×", with: ""))
                        .font(.system(size: selected ? 13 : 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(selected ? Color.yellow : Color.white)
                        .frame(width: selected ? 40 : 32, height: selected ? 40 : 32)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .accessibilityLabel("Zoom \(ZoomFormatting.label(value))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if !model.zoomChoices.contains(where: { abs($0-model.zoom) < 0.05 }) {
                Text(ZoomFormatting.label(model.zoom))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.yellow)
                    .padding(8)
                    .background(.black.opacity(0.55), in: Capsule())
            }
            if model.zoomQuality.quality(at: model.zoom) == .digital {
                Button { showZoomHelp = true } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .padding(8)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .accessibilityLabel("Posible pérdida de detalle al ampliar")
            }
        }
        .alert("Zoom digital", isPresented: $showZoomHelp) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text("El aumento digital puede reducir el detalle de la imagen.")
        }
    }

 }
