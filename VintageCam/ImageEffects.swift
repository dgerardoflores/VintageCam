import CoreImage
import Metal
import CoreGraphics

enum ImageEffects {
    private static let context: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        }
        return CIContext(options: [.cacheIntermediates: false])
    }()

    static func apply(_ image: CGImage, settings s: EditSettings, space: CGColorSpace) throws -> CGImage {
        guard s.hasImageEffects else { return image }
        let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var ci = CIImage(cgImage: image)
        func filter(_ name: String, _ values: [String: Any]) {
            ci = ci.applyingFilter(name, parameters: values).cropped(to: extent)
        }
        if s.exposure != 0 {
            filter("CIExposureAdjust", [kCIInputEVKey: s.exposure])
        }
        if s.brightness != 0 || s.contrast != 1 || s.saturation != 1 {
            filter("CIColorControls", [kCIInputBrightnessKey: s.brightness,
                                       kCIInputContrastKey: s.contrast,
                                       kCIInputSaturationKey: s.saturation])
        }
        if s.warmth != 0 {
            let w = CGFloat(s.warmth) * 0.13
            filter("CIColorMatrix", ["inputRVector": CIVector(x: 1+w, y: 0, z: 0, w: 0),
                                     "inputBVector": CIVector(x: 0, y: 0, z: 1-w, w: 0)])
        }
        if s.shadows != 0 || s.highlights != 0 {
            filter("CIToneCurve", [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: 0.25, y: 0.25 + s.shadows*0.14),
                "inputPoint2": CIVector(x: 0.5, y: 0.5),
                "inputPoint3": CIVector(x: 0.75, y: 0.75 + s.highlights*0.14),
                "inputPoint4": CIVector(x: 1, y: 1)])
        }
        let scale = min(extent.width, extent.height)
        if s.halation > 0 {
            let original = ci
            let lum = CIVector(x: 0.6378, y: 2.1456, z: 0.2166, w: 0)
            var glow = ci.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": lum, "inputGVector": lum, "inputBVector": lum,
                "inputBiasVector": CIVector(x: -2.15, y: -2.15, z: -2.15, w: 0)])
            glow = glow.applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
            glow = glow.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: scale*0.009])
            let h = CGFloat(s.halation)
            glow = glow.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.32*h, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0.065*h, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.025*h, w: 0)])
            ci = glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: original]).cropped(to: extent)
        }
        if s.bloom > 0 {
            ci = ci.clampedToExtent().applyingFilter("CIBloom", parameters: [
                kCIInputRadiusKey: scale*0.012, kCIInputIntensityKey: s.bloom*0.65]).cropped(to: extent)
        }
        if s.vignette > 0 {
            filter("CIVignette", [kCIInputRadiusKey: scale*0.72, kCIInputIntensityKey: s.vignette*0.8])
        }
        guard let result = context.createCGImage(ci, from: extent, format: .RGBA8, colorSpace: space) else {
            throw PhotoFilter.Failure.render
        }
        return result
    }
}
