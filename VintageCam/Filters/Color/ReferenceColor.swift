import CoreImage
import Foundation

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
