import CoreImage
import Foundation

// Efectos ópticos locales, expresados en coordenadas de la imagen.
enum FilmOptics {
    struct Profile {
        var halo: Double = 0
        var radius: Double = 0.006
        var threshold: Double = 0.72
        var grainSize: CGFloat = 1
        var monochrome: Bool = false
    }

    static func profile(_ style: PhotoStyle) -> Profile {
        switch style {
        case .golden35, .goldenHour: return Profile(halo: 0.24, radius: 0.007, threshold: 0.74, grainSize: 1.15)
        case .nightFlash, .compactFlash: return Profile(halo: 0.32, radius: 0.005, threshold: 0.69, grainSize: 1.05)
        case .tokyoNight, .nightCity: return Profile(halo: 0.38, radius: 0.009, threshold: 0.66, grainSize: 1.20)
        case .instantSoft, .polaroid600: return Profile(halo: 0.19, radius: 0.008, threshold: 0.73, grainSize: 1.35)
        case .cinemaTeal, .roseFilm: return Profile(halo: 0.20, radius: 0.007, threshold: 0.73, grainSize: 1.15)
        case .sundayFilm: return Profile(halo: 0.14, radius: 0.006, threshold: 0.76, grainSize: 1.10)
        case .silverGrain, .silverMono, .noir: return Profile(halo: 0.10, radius: 0.005, threshold: 0.76, grainSize: 1.30, monochrome: true)
        case .chrome80: return Profile(halo: 0.06, radius: 0.004, threshold: 0.80, grainSize: 0.80)
        case .porcelain, .editorial160, .softPortrait, .airyCream:
            return Profile(halo: 0.07, radius: 0.006, threshold: 0.79, grainSize: 0.85)
        case .muted400, .faded2000, .cocoa:
            return Profile(halo: 0.12, radius: 0.006, threshold: 0.76, grainSize: 1.25)
        default: return Profile()
        }
    }

    private static let highlightKernel = CIColorKernel(source: """
        kernel vec4 highlights(__sample pixel, float threshold) {
            float y = dot(pixel.rgb, vec3(0.229, 0.692, 0.079));
            float h = max(0.0, y - threshold) * smoothstep(threshold - 0.04, threshold + 0.04, y);
            return vec4(vec3(h), 1.0);
        }
        """)

    static func halation(_ image: CIImage, source: CIImage, amount: Double,
                         radius: Double = 0.006, threshold: Double = 0.72,
                         monochrome: Bool = false) -> CIImage {
        guard amount > 0 else { return image }
        let extent = image.extent
        let glowInput = highlightKernel?.apply(extent: extent, arguments: [source, threshold])
        let fallback = source.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.229, y: 0.692, z: 0.079, w: 0),
            "inputGVector": CIVector(x: 0.229, y: 0.692, z: 0.079, w: 0),
            "inputBVector": CIVector(x: 0.229, y: 0.692, z: 0.079, w: 0),
            "inputBiasVector": CIVector(x: -threshold, y: -threshold, z: -threshold, w: 0)
        ]).applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
        ])
        var glow = glowInput ?? fallback
        // Two spatial scales approximate short and long scattering tails.
        let radiusPixels = max(1, min(extent.width, extent.height)*radius)
        let narrow = glow.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [
            kCIInputRadiusKey: radiusPixels * 0.55
        ]).cropped(to: extent)
        let wide = glow.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [
            kCIInputRadiusKey: radiusPixels * 1.8
        ]).cropped(to: extent)
        glow = narrow.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: wide, kCIInputTimeKey: 0.25
        ]).cropped(to: extent)
        let a = min(1, max(0, amount))
        let g = monochrome ? 0.13 : 0.055
        let b = monochrome ? 0.13 : 0.018
        let r = monochrome ? 0.13 : 0.20
        glow = glow.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: r*a, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: g*a, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: b*a, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
        return glow.applyingFilter("CIScreenBlendMode", parameters: [
            kCIInputBackgroundImageKey: image
        ]).cropped(to: extent)
    }

    private static let noise: CIImage = {
        let side = 512
        var state: UInt64 = 0xA91F_642D_19B3
        func random() -> Double {
            state = 2862933555777941757 &* state &+ 3037000493
            return Double((state >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
        }
        var bytes = [UInt8]()
        bytes.reserveCapacity(side*side*4)
        for _ in 0..<(side*side) {
            let value = UInt8(min(255, max(0, Int(127.5 + (random()+random()+random()-1.5)*66))))
            bytes.append(value); bytes.append(value); bytes.append(value); bytes.append(255)
        }
        return CIImage(bitmapData: Data(bytes), bytesPerRow: side*4, size: CGSize(width: side, height: side),
                       format: .RGBA8, colorSpace: nil)
    }()

    private static func tiledNoise(scale: CGFloat, offset: CGFloat) -> CIImage {
        let image = noise.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: offset, y: offset*0.61))
        #if os(macOS)
        return image.applyingFilter("CIAffineTile")
        #else
        return image.applyingFilter("CIAffineTile", parameters: ["inputTransform": NSValue(cgAffineTransform: .identity)])
        #endif
    }

    static func grain(_ image: CIImage, amount: Double, size: CGFloat, pixelScale: CGFloat) -> CIImage {
        guard amount > 0 else { return image }
        let extent = image.extent
        let scale = max(0.35, min(3.5, size * pixelScale))
        let fine = tiledNoise(scale: scale, offset: 0).cropped(to: extent)
        let coarse = tiledNoise(scale: scale*2.1, offset: 137).cropped(to: extent)
        let texture = fine.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: coarse, kCIInputTimeKey: 0.22
        ]).cropped(to: extent)
        let textured = texture.applyingFilter("CISoftLightBlendMode", parameters: [
            kCIInputBackgroundImageKey: image
        ]).cropped(to: extent)
        let luma = CIVector(x: 0.229, y: 0.692, z: 0.079, w: 0)
        let weight = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": luma, "inputGVector": luma, "inputBVector": luma,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ]).applyingFilter("CIToneCurve", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0.25), "inputPoint1": CIVector(x: 0.18, y: 0.75),
            "inputPoint2": CIVector(x: 0.5, y: 1), "inputPoint3": CIVector(x: 0.82, y: 0.75),
            "inputPoint4": CIVector(x: 1, y: 0.30)
        ]).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: min(0.36, amount*4), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: min(0.36, amount*4), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: min(0.36, amount*4), w: 0)
        ])
        return textured.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: weight
        ]).cropped(to: extent)
    }
}
