import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum PhotoFilter {
    enum Failure: LocalizedError {
        case decode, render, encode
        var errorDescription: String? {
            switch self {
            case .decode: return "No se pudo abrir la imagen."
            case .render: return "No se pudo procesar la imagen."
            case .encode: return "No se pudo guardar el JPEG."
            }
        }
    }

    // Orientación EXIF y resolución original. JPEG sRGB de 8 bits.
    static func render(_ data: Data, strength: Double, preview: Bool) throws -> Data {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int else { throw Failure.decode }
            let size = preview ? min(1400, max(width, height)) : max(width, height)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: size
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure.decode }
            let w = image.width, h = image.height
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space, bitmapInfo: info),
                  let data = ctx.data else { throw Failure.render }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let pixels = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
            let amount = Float(max(0, min(1, strength)))
            var seed: UInt32 = 123456789
            for y in 0..<h {
                let dy = (Float(y) / Float(h) - 0.5) * 2
                for x in 0..<w {
                    let k = (y * w + x) * 4
                    let r = Float(pixels[k]) / 255, g = Float(pixels[k+1]) / 255, b = Float(pixels[k+2]) / 255
                    let l = 0.2126*r + 0.7152*g + 0.0722*b
                    let mid = 1 - abs(2*l - 1)
                    seed ^= seed << 13
                    seed ^= seed >> 17
                    seed ^= seed << 5
                    let grain = (Float(seed & 65535) / 65535 - 0.5) * 0.040
                    let dx = (Float(x) / Float(w) - 0.5) * 2
                    let edge = max(0, (dx*dx + dy*dy - 0.55) / 1.45)
                    let vignette = 1 - 0.06 * edge * edge
                    func channel(_ c: Float, _ lift: Float, _ warm: Float) -> UInt8 {
                        let muted = l + (c-l)*0.84
                        let faded = (muted*0.91 + lift + warm*(0.55 + 0.45*mid)) * vignette
                        let value = c + amount*(faded - c + grain)
                        return UInt8(max(0, min(255, Int(value*255 + 0.5))))
                    }
                    pixels[k] = channel(r, 0.047, 0.033)
                    pixels[k+1] = channel(g, 0.037, 0.010)
                    pixels[k+2] = channel(b, 0.029, -0.021)
                }
            }
            guard let result = ctx.makeImage() else { throw Failure.render }
            let output = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw Failure.encode
            }
            CGImageDestinationAddImage(writer, result, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
            guard CGImageDestinationFinalize(writer) else { throw Failure.encode }
            return output as Data
        }
    }
}
