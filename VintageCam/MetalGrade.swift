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

    static func apply(_ input: CIImage, style: PhotoStyle, intensity: Double, grain: Double) -> CIImage {
        let amount = min(1, max(0, intensity))
        guard style != .unfiltered, amount > 0 else { return input }
        let extent = input.extent
        let original = style == .originalVintage
        let r = style.recipe
        let saturation = original ? 0.84 : Double(r.saturation)
        let contrast = original ? 0.94 : Double(r.contrast)
        let lift = original ? 0.006 : Double(r.lift) * 0.35
        let warmth = original ? 0.025 : Double(r.warmth)
        let tint = original ? 0.003 : Double(r.tint)
        let teal = original ? 0 : Double(r.shadowTeal)
        let gold = original ? 0 : Double(r.highlightGold)
        let exposure = original ? 1 : Double(r.exposure)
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
        let vignette = original ? 0.045 : Double(r.vignette)
        if vignette > 0 {
            ci = ci.applyingFilter("CIVignette", parameters: [
                kCIInputRadiusKey: min(extent.width, extent.height)*0.78,
                kCIInputIntensityKey: vignette*4]).cropped(to: extent)
        }
        let grainAmount = (original ? 0.016 : Double(r.grain)*0.4) * max(0, min(2, grain))
        if grainAmount > 0 {
            let n = CGFloat(grainAmount)
            let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!.cropped(to: extent)
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: n, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: n, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: n, y: 0, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: -n/2, y: -n/2, z: -n/2, w: 1)])
            ci = noise.applyingFilter("CIAdditionCompositing",
                                      parameters: [kCIInputBackgroundImageKey: ci]).cropped(to: extent)
        }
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
