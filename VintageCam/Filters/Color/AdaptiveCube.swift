import CoreImage
import Foundation

// Shared linear-sRGB adaptive transform. Quantized scene weights keep the cube cache bounded.
enum AdaptiveCube {
    private static let cache: NSCache<NSString, NSData> = {
        let c = NSCache<NSString, NSData>()
        c.totalCostLimit = 12 * 1024 * 1024
        return c
    }()
    private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x-a)/(b-a)))
        return t*t*(3-2*t)
    }
    static func weights(luma: Double, warmth: Double) -> (Int, Int, Int) {
        (Int(((1-smooth(0.18, 0.38, luma))*8).rounded()),
         Int((smooth(0.62, 0.85, luma)*8).rounded()),
         Int((smooth(0.12, 0.28, warmth)*8).rounded()))
    }
    static func make(_ base: Data, id: String, luma: Double, warmth: Double) -> Data {
        guard base.count == 33*33*33*4*MemoryLayout<Float>.size else { return base }
        let (d, b, w) = weights(luma: luma, warmth: warmth)
        guard d+b+w > 0 else { return base }
        let key = "\(id):\(d):\(b):\(w)" as NSString
        if let hit = cache.object(forKey: key) { return hit as Data }
        let strength = id == "originalVintage" ? 0.25 : 0.65
        let sat = 1 + strength * (-0.08*Double(d)/8 - 0.05*Double(w)/8 + 0.025*Double(b)/8)
        let warmthShift = strength * (0.006*Double(b)/8 - 0.004*Double(w)/8)
        var values = [Float](repeating: 0, count: 33*33*33*4)
        base.withUnsafeBytes { raw in
            for i in stride(from: 0, to: values.count, by: 4) {
                let r = Double(raw.loadUnaligned(fromByteOffset: i*4, as: Float.self))
                let g = Double(raw.loadUnaligned(fromByteOffset: (i+1)*4, as: Float.self))
                let b = Double(raw.loadUnaligned(fromByteOffset: (i+2)*4, as: Float.self))
                let y = min(1, max(0, 0.2126*r + 0.7152*g + 0.0722*b))
                let shift = warmthShift * 4*y*(1-y)
                let rr = y + (r-y)*sat + shift
                let gg = y + (g-y)*sat
                let bb = y + (b-y)*sat - shift
                var k = 1.0
                for v in [rr, gg, bb] {
                    if v > 1 { k = min(k, (1-y)/max(0.00001, v-y)) }
                    if v < 0 { k = min(k, y/max(0.00001, y-v)) }
                }
                values[i] = Float(y+(rr-y)*k)
                values[i+1] = Float(y+(gg-y)*k)
                values[i+2] = Float(y+(bb-y)*k)
                values[i+3] = 1
            }
        }
        let result = values.withUnsafeBytes { Data($0) }
        cache.setObject(result as NSData, forKey: key, cost: result.count)
        return result
    }
    static func apply(_ input: CIImage, base: Data, style: PhotoStyle, profile: AdaptiveProfile) -> CIImage {
        guard let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { return input }
        let data = make(base, id: style.rawValue, luma: profile.medianLuma, warmth: profile.meanWarmth)
        return input.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": 33, "inputCubeData": data, "inputColorSpace": space,
            "inputExtrapolate": true
        ]).cropped(to: input.extent)
    }
}
