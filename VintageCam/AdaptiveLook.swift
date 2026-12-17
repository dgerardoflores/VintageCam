import CoreImage
import CoreVideo
import Vision

// El buffer se conserva como resultado de Vision y se usa únicamente para lectura.
struct SubjectMask: @unchecked Sendable {
    let buffer: CVPixelBuffer
    var crop = CropSettings()

    func image(in extent: CGRect) -> CIImage? {
        let mask = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        let bounds = mask.extent
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let normalized = mask.transformed(by: CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
        let framed = crop.apply(to: normalized)
        return framed.transformed(by: CGAffineTransform(scaleX: extent.width / framed.extent.width,
                                                        y: extent.height / framed.extent.height))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
    }
}

struct AdaptiveProfile: Sendable {
    enum Scene: String, Sendable {
        case portrait = "Retrato", lowLight = "Luz baja", bright = "Luz intensa"
        case greenery = "Vegetación", food = "Comida", landscape = "Paisaje"
        case general = "General", fixed = "Fijo"
    }
    let scene: Scene
    let exposure: Double
    let grainScale: Double
    var mask: SubjectMask? = nil
    var subjectExposure: Double = 0
    var backgroundExposure: Double = 0
    var warmthCorrection: Double = 0
    var medianLuma: Double = 0.5
    var meanWarmth: Double = 0

    static let fixed = Self(scene: .fixed, exposure: 0, grainScale: 1)
}

enum AdaptiveLook {
    private static func ramp(_ x: Double, _ low: Double, _ high: Double) -> Double {
        let t = min(1, max(0, (x - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    private static func sceneLabel(_ labels: [VNClassificationObservation]) -> AdaptiveProfile.Scene? {
        let candidates = labels.filter { $0.confidence >= 0.15 }.prefix(8)
        for label in candidates {
            let name = label.identifier.lowercased()
            if ["food", "meal", "dish", "dessert", "cake", "cuisine"].contains(where: name.contains) {
                return .food
            }
            if ["forest", "plant", "flower", "vegetation", "tree"].contains(where: name.contains) {
                return .greenery
            }
            if ["landscape", "mountain", "beach", "seashore", "scenery", "sky"].contains(where: name.contains) {
                return .landscape
            }
        }
        return nil
    }

    private static func subjectMask(_ image: CIImage, handler: VNImageRequestHandler,
                                    portrait: Bool) -> SubjectMask? {
        if portrait {
            let people = VNGeneratePersonSegmentationRequest()
            people.qualityLevel = .balanced
            people.outputPixelFormat = kCVPixelFormatType_OneComponent8
            if (try? handler.perform([people])) != nil, let buffer = people.results?.first?.pixelBuffer {
                return SubjectMask(buffer: buffer)
            }
        }
        let foreground = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([foreground])) != nil,
              let result = foreground.results?.first, !result.allInstances.isEmpty,
              let buffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
        else { return nil }
        return SubjectMask(buffer: buffer)
    }

    // Mide la diferencia de luz entre regiones en una muestra pequeña.
    private static func regionalLight(_ image: CIImage, mask: SubjectMask) -> (Double, Double, Double)? {
        let extent = image.extent
        guard let maskImage = mask.image(in: extent),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let size = 64
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let transform = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .scaledBy(x: CGFloat(size) / extent.width, y: CGFloat(size) / extent.height)
        let sample = image.transformed(by: transform)
        let maskSample = maskImage.transformed(by: transform)
        var colors = [UInt8](repeating: 0, count: size * size * 4)
        var weights = [UInt8](repeating: 0, count: size * size * 4)
        colors.withUnsafeMutableBytes { bytes in
            if let base = bytes.baseAddress {
                MetalGrade.context.render(sample, toBitmap: base, rowBytes: size * 4,
                                          bounds: bounds, format: .RGBA8, colorSpace: space)
            }
        }
        weights.withUnsafeMutableBytes { bytes in
            if let base = bytes.baseAddress {
                MetalGrade.context.render(maskSample, toBitmap: base, rowBytes: size * 4,
                                          bounds: bounds, format: .RGBA8, colorSpace: nil)
            }
        }
        var subject = 0.0, background = 0.0, subjectWeight = 0.0, backgroundWeight = 0.0
        for i in stride(from: 0, to: colors.count, by: 4) {
            let m = Double(weights[i]) / 255
            let y = (0.2126 * Double(colors[i]) + 0.7152 * Double(colors[i+1])
                     + 0.0722 * Double(colors[i+2])) / 255
            subject += m * y
            background += (1 - m) * y
            subjectWeight += m
            backgroundWeight += 1 - m
        }
        let coverage = subjectWeight / Double(size * size)
        guard coverage > 0.06, coverage < 0.90 else { return nil }
        return (subject / subjectWeight, background / backgroundWeight, coverage)
    }

    static func analyze(_ image: CIImage, fast: Bool = false) -> AdaptiveProfile {
        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite, extent.width > 0, extent.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return .fixed }
        let normalized = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let scale = min(1, 96 / max(extent.width, extent.height))
        let width = max(1, Int((extent.width * scale).rounded()))
        let height = max(1, Int((extent.height * scale).rounded()))
        let sample = normalized.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / extent.width, y: CGFloat(height) / extent.height))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            if let address = buffer.baseAddress {
                MetalGrade.context.render(sample, toBitmap: address, rowBytes: width * 4,
                    bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8, colorSpace: space)
            }
        }
        var histogram = [Int](repeating: 0, count: 256)
        var warmth = 0.0, green = 0, count = 0
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 240 {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            let luma = min(255, max(0, Int((0.2126*r + 0.7152*g + 0.0722*b) * 255)))
            histogram[luma] += 1
            warmth += r - b
            if g > r * 1.08 && g > b * 1.08 { green += 1 }
            count += 1
        }
        guard count > 0 else { return .fixed }
        var accumulated = 0, median = 0
        for i in histogram.indices {
            accumulated += histogram[i]
            if accumulated * 2 >= count { median = i; break }
        }
        let light = Double(median) / 255
        let warmExcess = ramp(warmth / Double(count), 0.12, 0.28)
        let low = 1 - ramp(light, 0.18, 0.38)
        let bright = ramp(light, 0.62, 0.85)
        let foliage = ramp(Double(green) / Double(count), 0.08, 0.35)

        if fast {
            let scene: AdaptiveProfile.Scene = low > 0.65 ? .lowLight : (bright > 0.55 ? .bright : (foliage > 0.55 ? .greenery : .general))
            return AdaptiveProfile(scene: scene, exposure: 0.035 * low - 0.08 * bright,
                                   grainScale: 1 - 0.75 * low, warmthCorrection: 0.008 * warmExcess,
                                   medianLuma: light, meanWarmth: warmth / Double(count))
        }

        let visionScale = min(1, 768 / max(extent.width, extent.height))
        let visionImage = normalized.transformed(by: CGAffineTransform(scaleX: visionScale, y: visionScale))
        let handler = VNImageRequestHandler(ciImage: visionImage, options: [:])
        let faces = VNDetectFaceRectanglesRequest()
        let classification = VNClassifyImageRequest()
        try? handler.perform([faces])
        try? handler.perform([classification])
        let portrait = (faces.results ?? []).contains { $0.confidence >= 0.65 && $0.boundingBox.width >= 0.045 }
        let label = sceneLabel(classification.results ?? [])
        let scene: AdaptiveProfile.Scene
        if portrait { scene = .portrait }
        else if low > 0.65 { scene = .lowLight }
        else if let label { scene = label }
        else if bright > 0.55 { scene = .bright }
        else if foliage > 0.55 { scene = .greenery }
        else { scene = .general }

        var profile = AdaptiveProfile(scene: scene,
            exposure: (portrait ? 0.08 : 0.035) * low - 0.08 * bright,
            grainScale: 1 - 0.75 * low)
        profile.medianLuma = light
        profile.meanWarmth = warmth / Double(count)
        profile.warmthCorrection = (portrait ? 0.018 : 0.008) * warmExcess

        if portrait || scene == .food,
           let mask = subjectMask(visionImage, handler: handler, portrait: portrait),
           let (subject, background, _) = regionalLight(image, mask: mask) {
            if portrait { profile.mask = mask }
            let difference = background - subject
            // Ajustes pequeños y progresivos cuando el sujeto está a contraluz.
            let lift = min(0.30, max(0, difference - 0.08) * 0.85)
            if lift > 0.015 {
                profile.mask = mask
                profile.subjectExposure = lift
                profile.backgroundExposure = -min(0.10, max(0, background - 0.65) * 0.4)
            }
        }
        return profile
    }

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
