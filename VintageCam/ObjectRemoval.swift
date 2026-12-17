import SwiftUI
import CoreML
import CoreImage
import ImageIO

struct EraseStroke: Sendable {
    var points: [CGPoint]
    var diameter: CGFloat
}

actor ObjectRemoval {
    static let shared = ObjectRemoval()
    private var model: MLModel?
    private let size = 800

    enum Failure: LocalizedError {
        case missing, invalid, tooLarge, prediction
        var errorDescription: String? {
            switch self {
            case .missing: return "El modelo local no está incluido. Instala LaMa y vuelve a compilar la app."
            case .invalid: return "No se pudo preparar la imagen o la selección."
            case .tooLarge: return "La imagen supera el límite de memoria de esta herramienta."
            case .prediction: return "El modelo no pudo completar la eliminación."
            }
        }
    }

    private func loadModel() throws -> MLModel {
        if let model { return model }
        guard let url = Bundle.main.url(forResource: "LaMa", withExtension: "mlmodelc") else { throw Failure.missing }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let loaded = try MLModel(contentsOf: url, configuration: config)
        model = loaded
        return loaded
    }

    func erase(data: Data, strokes: [EraseStroke]) throws -> Data {
        try Task.checkCancellation()
        guard let raw = CIImage(data: data, options: [.applyOrientationProperty: true]),
              !raw.extent.isEmpty, !raw.extent.isInfinite else { throw Failure.invalid }
        let image = raw.transformed(by: CGAffineTransform(translationX: -raw.extent.minX, y: -raw.extent.minY))
        let extent = image.extent
        let w = extent.width, h = extent.height, short = min(w, h)
        guard w > 0, h > 0 else { throw Failure.invalid }
        guard w*h <= 24_000_000 else { throw Failure.tooLarge }
        let points = strokes.flatMap(\.points)
        guard !points.isEmpty else { throw Failure.invalid }
        var bounds = CGRect.null
        for stroke in strokes {
            let radius = max(1, stroke.diameter * short / 2)
            for p in stroke.points {
                let x = min(1, max(0, p.x))*w, y = min(1, max(0, p.y))*h
                bounds = bounds.union(CGRect(x: x-radius, y: y-radius, width: 2*radius, height: 2*radius))
            }
        }
        guard !bounds.isNull else { throw Failure.invalid }
        // Work on a square region with context. Clamp the source at photo edges.
        let side = max(64, max(bounds.width, bounds.height) * 1.65)
        let left = bounds.midX - side/2, top = bounds.midY - side/2
        let roi = CGRect(x: left, y: h-top-side, width: side, height: side)
        let scale = CGFloat(size)/side
        let region = image.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -roi.minX, y: -roi.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let square = CGRect(x: 0, y: 0, width: size, height: size)
        let context = MetalGrade.context
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let inputCG = context.createCGImage(region, from: square, format: .RGBA8, colorSpace: srgb),
              let maskContext = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { throw Failure.invalid }
        maskContext.setFillColor(gray: 0, alpha: 1)
        maskContext.fill(square)
        maskContext.translateBy(x: 0, y: CGFloat(size))
        maskContext.scaleBy(x: 1, y: -1)
        maskContext.setStrokeColor(gray: 1, alpha: 1)
        maskContext.setFillColor(gray: 1, alpha: 1)
        maskContext.setLineCap(.round)
        maskContext.setLineJoin(.round)
        for stroke in strokes {
            let mapped = stroke.points.map { CGPoint(x: ($0.x*w-left)*scale, y: ($0.y*h-top)*scale) }
            guard let first = mapped.first else { continue }
            let width = max(1, stroke.diameter*short*scale)
            maskContext.setLineWidth(width)
            if mapped.count == 1 {
                maskContext.fillEllipse(in: CGRect(x: first.x-width/2, y: first.y-width/2, width: width, height: width))
            } else {
                maskContext.beginPath()
                maskContext.move(to: first)
                for p in mapped.dropFirst() { maskContext.addLine(to: p) }
                maskContext.strokePath()
            }
        }
        guard let maskCG = maskContext.makeImage() else { throw Failure.invalid }
        let imageValue = try MLFeatureValue(cgImage: inputCG, pixelsWide: size, pixelsHigh: size,
                                            pixelFormatType: kCVPixelFormatType_32ARGB, options: nil)
        let maskValue = try MLFeatureValue(cgImage: maskCG, pixelsWide: size, pixelsHigh: size,
                                           pixelFormatType: kCVPixelFormatType_OneComponent8, options: nil)
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": imageValue, "mask": maskValue])
        defer { model = nil }
        let prediction = try loadModel().prediction(from: features)
        try Task.checkCancellation()
        guard let buffer = prediction.featureValue(for: "output")?.imageBufferValue else { throw Failure.prediction }
        // Materialize the model output before releasing Core ML's prediction buffers.
        guard let generatedCG = context.createCGImage(CIImage(cvPixelBuffer: buffer), from: square,
                                                       format: .RGBA8, colorSpace: srgb) else { throw Failure.prediction }
        let generated = CIImage(cgImage: generatedCG)
            .transformed(by: CGAffineTransform(scaleX: side/CGFloat(size), y: side/CGFloat(size)))
            .transformed(by: CGAffineTransform(translationX: roi.minX, y: roi.minY))
        let mask = CIImage(cgImage: maskCG, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(scaleX: side/CGFloat(size), y: side/CGFloat(size)))
            .transformed(by: CGAffineTransform(translationX: roi.minX, y: roi.minY))
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(1, side/CGFloat(size)*1.5)])
            .cropped(to: extent)
        let result = generated.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask
        ]).cropped(to: extent)
        guard let png = context.pngRepresentation(of: result, format: .RGBA8, colorSpace: srgb) else {
            throw Failure.invalid
        }
        return png
    }
}

struct ObjectRemovalView: View {
    @Environment(\.dismiss) private var dismiss
    let data: Data
    let image: UIImage
    let onApply: (Data) -> Void
    @State private var strokes: [EraseStroke] = []
    @State private var current: EraseStroke?
    @State private var diameter = 0.045
    @State private var result: Data?
    @State private var resultImage: UIImage?
    @State private var busy = false
    @State private var error: String?

    private func fitted(_ size: CGSize) -> CGSize {
        let scale = min(size.width / max(1, image.size.width), size.height / max(1, image.size.height))
        return CGSize(width: image.size.width*scale, height: image.size.height*scale)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text(result == nil ? "Pinta sobre el objeto que quieres eliminar." : "Revisa el resultado antes de aplicarlo.")
                    .font(.subheadline).foregroundStyle(.secondary)
                GeometryReader { geo in
                    let size = fitted(geo.size)
                    ZStack {
                        Image(uiImage: resultImage ?? image).resizable().scaledToFit()
                        if result == nil {
                            Canvas { context, canvas in
                                for stroke in strokes + (current.map { [$0] } ?? []) {
                                    guard let first = stroke.points.first else { continue }
                                    let width = stroke.diameter * min(canvas.width, canvas.height)
                                    func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x*canvas.width, y: p.y*canvas.height) }
                                    if stroke.points.count == 1 {
                                        let p = point(first)
                                        context.fill(Path(ellipseIn: CGRect(x: p.x-width/2, y: p.y-width/2, width: width, height: width)), with: .color(.red.opacity(0.55)))
                                    } else {
                                        var path = Path()
                                        path.move(to: point(first))
                                        for p in stroke.points.dropFirst() { path.addLine(to: point(p)) }
                                        context.stroke(path, with: .color(.red.opacity(0.55)),
                                                       style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                                    }
                                }
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        guard result == nil, !busy else { return }
                        let p = CGPoint(x: min(1, max(0, value.location.x/max(1,size.width))),
                                        y: min(1, max(0, value.location.y/max(1,size.height))))
                        if current == nil { current = EraseStroke(points: [p], diameter: diameter) }
                        else { current?.points.append(p) }
                    }.onEnded { _ in
                        if let current { strokes.append(current) }
                        current = nil
                    })
                    .position(x: geo.size.width/2, y: geo.size.height/2)
                }
                if result == nil {
                    HStack {
                        Image(systemName: "paintbrush")
                        Slider(value: $diameter, in: 0.015...0.15)
                            .accessibilityLabel("Tamaño del pincel")
                        Button("Deshacer") { if !strokes.isEmpty { strokes.removeLast() } }
                            .disabled(strokes.isEmpty || busy)
                    }
                    Button {
                        process()
                    } label: {
                        if busy { ProgressView() } else { Label("Eliminar con IA", systemImage: "wand.and.stars") }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(strokes.isEmpty || busy)
                } else {
                    HStack {
                        Button("Volver a pintar") { result = nil; resultImage = nil }
                        Spacer()
                        Button("Aplicar") { if let result { onApply(result); dismiss() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
                Text("Procesamiento local · salida SDR sin metadatos originales")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("Eliminar objetos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() }.disabled(busy) } }
            .alert("No se pudo eliminar", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Aceptar") { error = nil }
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled(busy)
    }

    private func process() {
        busy = true
        let selection = strokes
        Task {
            defer { busy = false }
            do {
                let output = try await ObjectRemoval.shared.erase(data: data, strokes: selection)
                guard let preview = UIImage(data: output) else { throw ObjectRemoval.Failure.invalid }
                result = output
                resultImage = preview
            } catch { self.error = error.localizedDescription }
        }
    }
}
