import CoreImage
import Metal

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
    private static let referenceCube: Data? = {
        guard let url = Bundle.main.url(forResource: "VintageReference", withExtension: "lut"),
              let data = try? Data(contentsOf: url),
              data.count == 33 * 33 * 33 * 4 * MemoryLayout<Float>.size else { return nil }
        return data
    }()

    private static func calibratedVintage(_ input: CIImage) -> CIImage {
        guard let cube = referenceCube,
              let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { return input }
        return input.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": 33,
            "inputCubeData": cube,
            "inputColorSpace": space,
            "inputExtrapolate": true
        ]).cropped(to: input.extent)
    }

    // Mezcla ruido neutro con baja opacidad para evitar sumar una capa opaca.
    private static func addingGrain(_ image: CIImage, amount: Double) -> CIImage {
        guard amount > 0, let random = CIFilter(name: "CIRandomGenerator")?.outputImage else { return image }
        let extent = image.extent
        let gray = random.cropped(to: extent).applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 0
        ])
        let textured = gray.applyingFilter("CISoftLightBlendMode", parameters: [
            kCIInputBackgroundImageKey: image
        ]).cropped(to: extent)
        return image.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: textured, kCIInputTimeKey: min(0.08, amount)
        ]).cropped(to: extent)
    }

    static func apply(_ input: CIImage, style: PhotoStyle, intensity: Double, grain: Double, adaptive: AdaptiveProfile = .fixed) -> CIImage {
        let amount = min(1, max(0, intensity))
        guard style != .unfiltered, amount > 0 else { return input }
        let extent = input.extent
        if style == .originalVintage {
            var graded = calibratedVintage(input)
            if adaptive.strength < 1 {
                graded = input.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: graded, kCIInputTimeKey: adaptive.strength
                ]).cropped(to: extent)
            }
            if adaptive.exposure != 0 {
                graded = graded.applyingFilter("CIExposureAdjust", parameters: [
                    kCIInputEVKey: adaptive.exposure
                ]).cropped(to: extent)
            }
            graded = addingGrain(graded, amount: 0.012 * max(0, min(2, grain)) * adaptive.grainScale)
            if amount == 1 { return graded }
            return input.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: graded, kCIInputTimeKey: amount
            ]).cropped(to: extent)
        }
        let r = style.recipe
        let saturation = Double(r.saturation)
        let contrast = Double(r.contrast)
        let lift = Double(r.lift) * 0.35
        let warmth = Double(r.warmth)
        let tint = Double(r.tint)
        let teal = Double(r.shadowTeal)
        let gold = Double(r.highlightGold)
        let exposure = Double(r.exposure)
        var ci = input.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: saturation, kCIInputContrastKey: contrast])
        let red = CGFloat(1 + warmth*1.25)
        let blue = CGFloat(1 - warmth*1.25)
        let s = CGFloat(teal), h = CGFloat(gold), t = CGFloat(tint)
        let e = CGFloat(exposure)
        // Matrices sin recortar los canales a 0…1 para conservar las luces HDR.
        let l: (CGFloat, CGFloat, CGFloat) = (0.2126, 0.7152, 0.0722)
        func vector(_ channel: Int, _ scale: CGFloat, _ luminance: CGFloat) -> CIVector {
            CIVector(x: (channel == 0 ? scale : 0) + l.0*luminance,
                     y: (channel == 1 ? scale : 0) + l.1*luminance,
                     z: (channel == 2 ? scale : 0) + l.2*luminance, w: 0)
        }
        ci = ci.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": vector(0, red*e, s+h),
            "inputGVector": vector(1, e, -0.35*s+0.4*h),
            "inputBVector": vector(2, blue*e, -0.5*s-h),
            "inputBiasVector": CIVector(x: CGFloat(lift)-s+t*0.5,
                                       y: CGFloat(lift)+0.35*s-t*0.5,
                                       z: CGFloat(lift)+0.5*s+t*0.5, w: 0)])
        let vignette = Double(r.vignette)
        if vignette > 0 {
            ci = ci.applyingFilter("CIVignette", parameters: [
                kCIInputRadiusKey: min(extent.width, extent.height)*0.78,
                kCIInputIntensityKey: vignette*4]).cropped(to: extent)
        }
        let grainAmount = Double(r.grain) * 0.4 * max(0, min(2, grain))
        ci = addingGrain(ci, amount: grainAmount)
        if amount < 1 {
            // Interpolación lineal de las dos imágenes, conservando rango extendido.
            let a = CGFloat(amount)
            let overlay = ci.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)])
            ci = overlay.applyingFilter("CISourceOverCompositing",
                                        parameters: [kCIInputBackgroundImageKey: input]).cropped(to: extent)
        }
        return ci.cropped(to: extent)
    }
}
