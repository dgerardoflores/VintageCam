import CoreImage
import CoreGraphics

enum ImageEffects {
    static func apply(_ image: CIImage, settings s: EditSettings) -> CIImage {
        guard s.hasImageEffects else { return image }
        let extent = image.extent
        var ci = image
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
            ci = FilmOptics.halation(ci, source: ci, amount: s.halation,
                                     radius: 0.009, threshold: 0.70)
        }
        if s.bloom > 0 {
            ci = ci.clampedToExtent().applyingFilter("CIBloom", parameters: [
                kCIInputRadiusKey: scale*0.012, kCIInputIntensityKey: s.bloom*0.65]).cropped(to: extent)
        }
        if s.vignette > 0 {
            filter("CIVignette", [kCIInputRadiusKey: scale*0.72, kCIInputIntensityKey: s.vignette*0.8])
        }
        return ci.cropped(to: extent)
    }
}
