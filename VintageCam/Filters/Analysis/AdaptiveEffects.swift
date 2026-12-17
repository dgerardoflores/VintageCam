import CoreImage

extension AdaptiveLook {
    // Protege tonos de piel dentro de la máscara de persona.
    private static let skinCube: Data = {
        let n = 33
        func encode(_ x: Double) -> Double {
            x <= 0.0031308 ? 12.92*x : 1.055*pow(x, 1/2.4)-0.055
        }
        var values = [Float]()
        values.reserveCapacity(n*n*n*4)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let red = encode(Double(r)/32), green = encode(Double(g)/32), blue = encode(Double(b)/32)
                    let hi = max(red, max(green, blue)), lo = min(red, min(green, blue))
                    let c = hi-lo
                    let hue = c > 0.0001 ? 60*((green-blue)/c) : 0
                    let angle = hue < 0 ? hue+360 : hue
                    let hueMask = ramp(angle, 3, 15) * (1-ramp(angle, 48, 68))
                    let weight = hueMask * ramp(red-green, -0.035, 0.035) * ramp(green-blue, -0.02, 0.04)
                        * ramp(c, 0.025, 0.13) * (1-ramp(hi, 0.94, 1))
                    let v = Float(weight)
                    values.append(v); values.append(v); values.append(v); values.append(1)
                }
            }
        }
        return values.withUnsafeBytes { Data($0) }
    }()

    static func protectSkin(_ image: CIImage, original: CIImage, profile: AdaptiveProfile, strength: Double) -> CIImage {
        guard profile.scene == .portrait, let person = profile.mask?.image(in: image.extent),
              let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { return image }
        let skin = original.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": 33, "inputCubeData": skinCube, "inputColorSpace": space
        ])
        let mask = skin.applyingFilter("CIMultiplyCompositing", parameters: [
            kCIInputBackgroundImageKey: person
        ]).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: strength, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: strength, w: 0)
        ])
        return original.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask
        ]).cropped(to: image.extent)
    }

    static func applyScene(_ image: CIImage, profile: AdaptiveProfile, preserveColor: Bool = false) -> CIImage {
        guard profile.scene != .fixed else { return image }
        let extent = image.extent
        var adjusted = image
        let saturation: Double
        switch profile.scene {
        case .food: saturation = 1.02
        case .landscape: saturation = 1.015
        case .greenery: saturation = 0.99
        case .portrait: saturation = 0.995
        default: saturation = 1
        }
        if !preserveColor && saturation != 1 {
            adjusted = adjusted.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: saturation
            ]).cropped(to: extent)
        }
        let warmth = CGFloat(profile.warmthCorrection)
        if !preserveColor && warmth > 0 {
            adjusted = adjusted.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 - warmth, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 + warmth, w: 0)
            ]).cropped(to: extent)
        }
        guard let mask = profile.mask?.image(in: extent),
              profile.subjectExposure != 0 || profile.backgroundExposure != 0 else { return adjusted }
        let subject = adjusted.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: profile.subjectExposure])
        let background = adjusted.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: profile.backgroundExposure])
        return subject.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask
        ]).cropped(to: image.extent)
    }
}
