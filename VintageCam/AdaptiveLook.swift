import CoreImage
import Vision

struct AdaptiveProfile: Sendable {
    enum Scene: String, Sendable {
        case portrait = "Retrato", lowLight = "Luz baja", bright = "Luz intensa"
        case greenery = "Vegetación", general = "General", fixed = "Fijo"
    }
    let scene: Scene
    let strength: Double
    let exposure: Double
    let grainScale: Double

    static let fixed = Self(scene: .fixed, strength: 1, exposure: 0, grainScale: 1)
}

enum AdaptiveLook {
    private static func ramp(_ x: Double, _ low: Double, _ high: Double) -> Double {
        let t = min(1, max(0, (x - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    // Se analiza una muestra pequeña de la imagen orientada. Los colores son indicios de escena.
    static func analyze(_ image: CIImage) -> AdaptiveProfile {
        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite, extent.width > 0, extent.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return .fixed }
        let scale = min(1, 96 / max(extent.width, extent.height))
        let width = max(1, Int((extent.width * scale).rounded()))
        let height = max(1, Int((extent.height * scale).rounded()))
        let normalized = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let sample = normalized.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / extent.width, y: CGFloat(height) / extent.height))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let address = buffer.baseAddress else { return }
            MetalGrade.context.render(sample, toBitmap: address, rowBytes: width * 4,
                bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8, colorSpace: space)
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
        let warm = warmth / Double(count)
        let greenFraction = Double(green) / Double(count)
        let low = 1 - ramp(light, 0.18, 0.38)
        let bright = ramp(light, 0.62, 0.85)
        let warmExcess = ramp(warm, 0.12, 0.28)
        let foliage = ramp(greenFraction, 0.08, 0.35)

        let faceScale = min(1, 512 / max(extent.width, extent.height))
        let faceImage = normalized.transformed(by: CGAffineTransform(scaleX: faceScale, y: faceScale))
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(ciImage: faceImage, options: [:])
        try? handler.perform([request])
        let portrait = (request.results ?? []).contains { $0.confidence >= 0.65 && $0.boundingBox.width >= 0.045 }
        let scene: AdaptiveProfile.Scene
        if portrait { scene = .portrait }
        else if low > 0.55 { scene = .lowLight }
        else if bright > 0.55 { scene = .bright }
        else if foliage > 0.55 { scene = .greenery }
        else { scene = .general }

        // Límites conservadores para mantener el carácter de la referencia.
        let reduction = (portrait ? 0.12 : 0.22) * warmExcess
            + (portrait ? 0.12 : 0.18) * low + 0.10 * bright + (portrait ? 0 : 0.08) * foliage
        return AdaptiveProfile(scene: scene, strength: max(0.65, 1 - reduction),
            exposure: (portrait ? 0.08 : 0.035) * low - 0.08 * bright,
            grainScale: 1 - 0.75 * low)
    }
}
