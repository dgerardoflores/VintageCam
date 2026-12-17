import CoreImage
import Foundation

// Aproximación digital de una copia instantánea en color, sin marco.
// La respuesta tonal y el color se calculan en sRGB y se almacenan en una
// tabla lineal para que Core Image gestione los perfiles de entrada y salida.
enum Polaroid600Look {
    private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }

    private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = clamp((x - a) / (b - a))
        return t * t * (3 - 2 * t)
    }

    private static func encode(_ x: Double) -> Double {
        x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
    }

    private static func linear(_ x: Double) -> Double {
        let v = clamp(x)
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    // Curva suave con negros ligeramente elevados y compresión de luces.
    private static func tone(_ x: Double) -> Double {
        let xs = [0.0, 0.10, 0.25, 0.50, 0.75, 0.90, 1.0]
        let ys = [0.025, 0.112, 0.260, 0.515, 0.756, 0.889, 0.982]
        let v = clamp(x)
        let i = min(xs.count - 2, (0..<(xs.count - 1)).first { v <= xs[$0 + 1] } ?? (xs.count - 2))
        let width = xs[i + 1] - xs[i]
        func slope(_ j: Int) -> Double {
            if j == 0 { return (ys[1] - ys[0]) / (xs[1] - xs[0]) }
            if j == xs.count - 1 { return (ys[j] - ys[j - 1]) / (xs[j] - xs[j - 1]) }
            return (ys[j + 1] - ys[j - 1]) / (xs[j + 1] - xs[j - 1])
        }
        let t = (v - xs[i]) / width
        let t2 = t * t, t3 = t2 * t
        return (2*t3 - 3*t2 + 1)*ys[i] + (t3 - 2*t2 + t)*width*slope(i)
            + (-2*t3 + 3*t2)*ys[i + 1] + (t3 - t2)*width*slope(i + 1)
    }

    private static let cube: Data = {
        let n = 33
        var rgba = [Float]()
        rgba.reserveCapacity(n * n * n * 4)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let red = encode(Double(r) / Double(n - 1))
                    let green = encode(Double(g) / Double(n - 1))
                    let blue = encode(Double(b) / Double(n - 1))
                    let y = 0.2126 * red + 0.7152 * green + 0.0722 * blue
                    let mapped = tone(y)
                    let foliage = smooth(0.015, 0.20, green - max(red, blue))
                    let cool = smooth(0.025, 0.24, blue - red)
                    let saturation = 0.96 - 0.10 * foliage - 0.045 * cool
                    let warmth = 0.65 + 0.35 * smooth(0.08, 0.65, y)
                    let outR = mapped + (red - y) * saturation + 0.014 * warmth + 0.006 * foliage
                    let outG = mapped + (green - y) * saturation + 0.004 * warmth
                    let outB = mapped + (blue - y) * saturation - 0.015 * warmth - 0.007 * foliage
                    rgba.append(Float(linear(outR)))
                    rgba.append(Float(linear(outG)))
                    rgba.append(Float(linear(outB)))
                    rgba.append(1)
                }
            }
        }
        return rgba.withUnsafeBytes { Data($0) }
    }()

    static func apply(_ input: CIImage, profile: AdaptiveProfile) -> CIImage {
        AdaptiveCube.apply(input, base: cube, style: .polaroid600, profile: profile)
    }
}
