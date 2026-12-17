import SwiftUI

struct ColorToolsView: View {
    @Binding var tools: ColorTools
    @State private var color = "Red"

    private func band(_ key: WritableKeyPath<HueBand, Double>) -> Binding<Double> {
        Binding(get: { (tools.bands[color] ?? HueBand())[keyPath: key] },
                set: { value in
                    var band = tools.bands[color] ?? HueBand()
                    band[keyPath: key] = value
                    tools.bands[color] = band
                })
    }

    var body: some View {
        DisclosureGroup("Curvas y HSL") {
            VStack(spacing: 10) {
                GeometryReader { geometry in
                    let w = geometry.size.width, h = geometry.size.height
                    ZStack {
                        Rectangle().fill(.white.opacity(0.06))
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: h))
                            let points = [(0.25, 0.25+tools.shadows*0.16),
                                          (0.5, 0.5+tools.midtones*0.16),
                                          (0.75, 0.75+tools.highlights*0.16), (1.0, 1.0)]
                            for (x, y) in points { path.addLine(to: CGPoint(x: x*w, y: (1-y)*h)) }
                        }.stroke(.white, lineWidth: 2)
                    }
                }.frame(height: 90).accessibilityLabel("Curva tonal")
                slider("Sombras", $tools.shadows)
                slider("Medios tonos", $tools.midtones)
                slider("Luces", $tools.highlights)
                Picker("Color", selection: $color) {
                    ForEach(ColorTools.colors, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
                slider("Tono", band(\.hue))
                slider("Saturación", band(\.saturation))
                slider("Luminancia", band(\.luminance))
                Button("Restablecer curvas y HSL") {
                    let reference = tools.reference
                    tools = ColorTools()
                    tools.reference = reference
                }.font(.caption)
            }.padding(.top, 8)
        }
    }

    private func slider(_ name: String, _ value: Binding<Double>) -> some View {
        VStack {
            HStack { Text(name); Spacer(); Text(value.wrappedValue, format: .number.precision(.fractionLength(2))) }
                .font(.caption)
            Slider(value: value, in: -1...1).accessibilityLabel(name)
        }
    }
}
