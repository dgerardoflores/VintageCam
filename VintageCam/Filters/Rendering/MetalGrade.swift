import CoreImage
import Metal
import OSLog

// Core Image conserva los valores extendidos en el espacio de trabajo lineal.
// El contexto reutiliza la GPU Metal y Core Image administra sus teselas.
enum MetalGrade {
    static let context: CIContext = {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!,
            .workingFormat: CIFormat.RGBAh.rawValue,
            .cacheIntermediates: false
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    // Tabla calibrada con una pareja de referencia. RGBA Float32 lineal, rojo como eje rápido.
    private static let logger = Logger(subsystem: "com.gerardoflores.vintagecam", category: "Color")

    private static let referenceCube: Data? = {
        guard let url = Bundle.main.url(forResource: "VintageReference", withExtension: "lut"),
              let data = try? Data(contentsOf: url),
              data.count == 33 * 33 * 33 * 4 * MemoryLayout<Float>.size else {
            logger.error("VintageReference.lut ausente o inválida. Se usará el estilo alternativo.")
            return nil
        }
        return data
    }()

    static var referenceAvailable: Bool { referenceCube != nil }

    private static func calibratedVintage(_ input: CIImage, profile: AdaptiveProfile) -> CIImage {
        guard let cube = referenceCube,
              let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { return Polaroid600Look.apply(input, profile: profile) }
        return input.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": 33,
            "inputCubeData": cube,
            "inputColorSpace": space,
            "inputExtrapolate": true
        ]).cropped(to: input.extent)
    }

    static func apply(_ input: CIImage, style: PhotoStyle, intensity: Double, grain: Double, adaptive: AdaptiveProfile = .fixed, textureScale: CGFloat = 0.6) -> CIImage {
        let amount = min(1, max(0, intensity))
        guard style != .unfiltered, amount > 0 else { return input }
        let extent = input.extent
        if style == .polaroid600 {
            var developed = Polaroid600Look.apply(input, profile: adaptive)
            if adaptive.exposure != 0 {
                developed = developed.applyingFilter("CIExposureAdjust", parameters: [
                    kCIInputEVKey: adaptive.exposure
                ]).cropped(to: extent)
            }
            developed = AdaptiveLook.applyScene(developed, profile: adaptive)
            developed = AdaptiveLook.protectSkin(developed, original: input, profile: adaptive, strength: 0.12)
            let optics = FilmOptics.profile(style)
            developed = FilmOptics.halation(developed, source: input, amount: optics.halo,
                                            radius: optics.radius, threshold: optics.threshold)
            let textured = FilmOptics.grain(developed, amount: 0.035 * max(0, min(2, grain)) * adaptive.grainScale,
                                            size: optics.grainSize, pixelScale: textureScale)
            if amount == 1 { return textured }
            return input.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: textured, kCIInputTimeKey: amount
            ]).cropped(to: extent)
        }
        if style == .originalVintage {
            // Keep the calibrated reference stable until scene adaptation is validated on real pairs.
            var graded = calibratedVintage(input, profile: .fixed)
            graded = FilmOptics.grain(graded, amount: 0.012 * max(0, min(2, grain)),
                                      size: 1, pixelScale: textureScale)
            if amount == 1 { return graded }
            return input.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: graded, kCIInputTimeKey: amount
            ]).cropped(to: extent)
        }
        var developed: CIImage
        if [.golden35, .nightFlash, .chrome80, .cinemaTeal, .nightCity].contains(style), let cube = FilmEmulsion.cube(style) {
            developed = AdaptiveCube.apply(input, base: cube, style: style, profile: adaptive)
        } else {
            developed = FilmEmulsion.apply(input, style: style)
        }
        if adaptive.exposure != 0 {
            developed = developed.applyingFilter("CIExposureAdjust", parameters: [
                kCIInputEVKey: adaptive.exposure]).cropped(to: extent)
        }
        developed = AdaptiveLook.applyScene(developed, profile: adaptive, preserveColor: true)
        if style != .silverMono && style != .noir && style != .silverGrain {
            developed = AdaptiveLook.protectSkin(developed, original: input, profile: adaptive, strength: 0.10)
        }
        let texture = FilmEmulsion.grain(style) * max(0, min(2, grain)) * adaptive.grainScale
        let optics = FilmOptics.profile(style)
        developed = FilmOptics.halation(developed, source: input, amount: optics.halo,
                                        radius: optics.radius, threshold: optics.threshold, monochrome: optics.monochrome)
        let textured = FilmOptics.grain(developed, amount: texture, size: optics.grainSize, pixelScale: textureScale)
        if amount == 1 { return textured }
        return input.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: textured, kCIInputTimeKey: amount
        ]).cropped(to: extent)
    }
}
