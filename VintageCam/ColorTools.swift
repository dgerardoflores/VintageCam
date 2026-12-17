import CoreImage
import Foundation

struct HueBand: Codable, Equatable, Sendable {
    var hue = 0.0
    var saturation = 0.0
    var luminance = 0.0
}

struct ReferenceColor: Codable, Equatable, Sendable {
    var gain: [Double]
    var offset: [Double]

    static func estimate(source: Data, reference: Data) throws -> Self {
        func moments(_ data: Data) throws -> ([Double], [Double]) {
            guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
                  !image.extent.isEmpty, !image.extent.isInfinite,
                  let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { throw PhotoFilter.Failure.decode }
            let e = image.extent
            let sample = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                .transformed(by: CGAffineTransform(scaleX: 64/e.width, y: 64/e.height))
            var pixels = [Float](repeating: 0, count: 64*64*4)
            pixels.withUnsafeMutableBytes { buffer in
                MetalGrade.context.render(sample, toBitmap: buffer.baseAddress!, rowBytes: 64*4*MemoryLayout<Float>.size,
                    bounds: CGRect(x: 0, y: 0, width: 64, height: 64), format: .RGBAf, colorSpace: space)
            }
            var sum = [Double](repeating: 0, count: 3), squares = sum
            for i in stride(from: 0, to: pixels.count, by: 4) {
                for c in 0..<3 {
                    let x = min(1, max(0, Double(pixels[i+c])))
                    sum[c] += x; squares[c] += x*x
                }
            }
            let mean = sum.map { $0/4096 }
            return (mean, (0..<3).map { sqrt(max(0, squares[$0]/4096-mean[$0]*mean[$0])) })
        }
        let (a, sa) = try moments(source), (b, sb) = try moments(reference)
        let gain = (0..<3).map { sa[$0] < 0.015 ? 1 : min(1.4, max(0.7, sb[$0]/sa[$0])) }
        return Self(gain: gain, offset: (0..<3).map { min(0.12, max(-0.12, b[$0]-a[$0]*gain[$0])) })
    }
}

struct ColorTools: Codable, Equatable, Sendable {
    var shadows = 0.0
    var midtones = 0.0
    var highlights = 0.0
    var bands: [String: HueBand] = [:]
    var reference: ReferenceColor?
    static let colors = ["Red", "Yellow", "Green", "Aqua", "Blue", "Magenta"]

    func apply(to input: CIImage) -> CIImage {
        var image = input
        let extent = input.extent
        if let reference, reference.gain.count == 3, reference.offset.count == 3 {
            let g = reference.gain, o = reference.offset
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: g[0], y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g[1], z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: g[2], w: 0),
                "inputBiasVector": CIVector(x: o[0], y: o[1], z: o[2], w: 0)])
        }
        if bands.values.contains(where: { $0 != HueBand() }) {
            var values: [String: Double] = [:]
            for (color, band) in bands where Self.colors.contains(color) {
                values["HueAdjustment"+color] = band.hue*100
                values["SaturationAdjustment"+color] = band.saturation*100
                values["LuminanceAdjustment"+color] = band.luminance*100
            }
            let preset = LightroomPreset(name: "HSL", values: values, curves: [:], unsupported: [])
            image = LightroomRenderer.apply(image, preset: preset, intensity: 1, grain: 0, textureScale: 1)
        }
        if shadows != 0 || midtones != 0 || highlights != 0 {
            image = image.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: 0.25, y: 0.25+shadows*0.16),
                "inputPoint2": CIVector(x: 0.5, y: 0.5+midtones*0.16),
                "inputPoint3": CIVector(x: 0.75, y: 0.75+highlights*0.16),
                "inputPoint4": CIVector(x: 1, y: 1)])
        }
        return image.cropped(to: extent)
    }
}
