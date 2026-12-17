import CoreImage

extension ColorTools {
    func apply(to input: CIImage) -> CIImage {
        var image = input
        let extent = input.extent
        if let reference, reference.gain.count == 3, reference.offset.count == 3 {
            let g = reference.gain, o = reference.offset
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: g[0], y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g[1], z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: g[2], w: 0),
                "inputBiasVector": CIVector(x: o[0], y: o[1], z: o[2], w: 0)])
        }
        if bands.values.contains(where: { $0 != HueBand() }) {
            var values: [String: Double] = [:]
            for (color, band) in bands where Self.colors.contains(color) {
                values["HueAdjustment"+color] = band.hue*100
                values["SaturationAdjustment"+color] = band.saturation*100
                values["LuminanceAdjustment"+color] = band.luminance*100
            }
            let preset = LightroomPreset(name: "HSL", values: values, curves: [:], unsupported: [])
            image = LightroomRenderer.apply(image, preset: preset, intensity: 1, grain: 0, textureScale: 1)
        }
        if shadows != 0 || midtones != 0 || highlights != 0 {
            image = image.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: 0.25, y: 0.25+shadows*0.16),
                "inputPoint2": CIVector(x: 0.5, y: 0.5+midtones*0.16),
                "inputPoint3": CIVector(x: 0.75, y: 0.75+highlights*0.16),
                "inputPoint4": CIVector(x: 1, y: 1)])
        }
        return image.cropped(to: extent)
    }
}
