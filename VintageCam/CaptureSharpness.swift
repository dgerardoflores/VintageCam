import Foundation
import CoreGraphics
import ImageIO

enum SharpnessVerdict: Sendable {
    case likelyBlurred, acceptable, inconclusive
}

struct SharpnessReport: Sendable {
    let verdict: SharpnessVerdict
    let ratio: Double
    let texture: Double
}

enum CaptureSharpness {
    // Compare luminance curvature and gradient energy in the most textured regions.
    // Low-texture images are deliberately left undecided.
    static func measure(_ pixels: [UInt8], width: Int, height: Int) -> SharpnessReport {
        guard width >= 32, height >= 32, pixels.count == width * height else {
            return SharpnessReport(verdict: .inconclusive, ratio: 0, texture: 0)
        }
        var smooth = [Double](repeating: 0, count: width * height)
        for y in 1..<(height-1) {
            for x in 1..<(width-1) {
                let i = y * width + x
                smooth[i] = Double(Int(pixels[i]) * 4 + Int(pixels[i-1]) + Int(pixels[i+1])
                    + Int(pixels[i-width]) + Int(pixels[i+width])) / (8 * 255)
            }
        }
        var tiles: [(lap: Double, gradient: Double, count: Int)] = []
        let stepX = width / 4, stepY = height / 4
        for ty in 0..<4 {
            for tx in 0..<4 {
                var lap = 0.0, gradient = 0.0, count = 0
                let x0 = max(2, tx * stepX), x1 = min(width - 2, (tx + 1) * stepX)
                let y0 = max(2, ty * stepY), y1 = min(height - 2, (ty + 1) * stepY)
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        let i = y * width + x
                        let dx = smooth[i+1] - smooth[i], dy = smooth[i+width] - smooth[i]
                        let curvature = smooth[i-1] + smooth[i+1] + smooth[i-width] + smooth[i+width] - 4 * smooth[i]
                        gradient += dx*dx + dy*dy
                        lap += curvature*curvature
                        count += 1
                    }
                }
                if count > 0 { tiles.append((lap, gradient, count)) }
            }
        }
        let strongest = tiles.sorted { $0.gradient / Double($0.count) > $1.gradient / Double($1.count) }.prefix(4)
        let lap = strongest.reduce(0) { $0 + $1.lap }
        let gradient = strongest.reduce(0) { $0 + $1.gradient }
        let count = strongest.reduce(0) { $0 + $1.count }
        let texture = sqrt(gradient / Double(max(1, count)))
        let ratio = lap / max(0.000001, gradient)
        let verdict: SharpnessVerdict = texture < 0.012 ? .inconclusive : (ratio < 0.12 ? .likelyBlurred : .acceptable)
        return SharpnessReport(verdict: verdict, ratio: ratio, texture: texture)
    }

    static func review(_ data: Data) -> (SharpnessReport, CGImage?) {
        let unknown = SharpnessReport(verdict: .inconclusive, ratio: 0, texture: 0)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024
              ] as CFDictionary) else { return (unknown, nil) }
        let width = image.width, height = image.height
        guard width >= 32, height >= 32,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue), let bytes = context.data else { return (unknown, image) }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = Array(UnsafeBufferPointer(start: bytes.bindMemory(to: UInt8.self, capacity: width * height),
                                                count: width * height))
        return (measure(pixels, width: width, height: height), image)
    }
}
