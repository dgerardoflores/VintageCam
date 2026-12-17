import CoreGraphics
import Vision

// La puntuación estética de Vision complementa las mediciones relativas al original.
enum QualityReview {
    struct Report: Sendable {
        let accepted: Bool
        let visionUsed: Bool
        let reasons: [String]
    }

    private struct Metrics {
        let clipped: Double
        let detail: Double
        let channelClipping: Double
        let saturation: Double
    }

    private static func sample(_ image: CGImage, maxSide: Int = 384) -> CGImage? {
        let scale = min(1, Double(maxSide) / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func metrics(_ image: CGImage) -> Metrics? {
        let width = image.width, height = image.height
        guard width > 1, height > 1, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var luma = [Double](repeating: 0, count: width * height)
        var clipped = 0, channelClipped = 0
        var saturation = 0.0
        for i in luma.indices {
            let r = Double(pixels[i*4]) / 255, g = Double(pixels[i*4+1]) / 255
            let b = Double(pixels[i*4+2]) / 255
            luma[i] = 0.2126*r + 0.7152*g + 0.0722*b
            if luma[i] < 0.015 || luma[i] > 0.985 { clipped += 1 }
            let hi = max(r, max(g,b)), lo = min(r, min(g,b))
            if hi >= 254.0/255 || hi <= 1.0/255 { channelClipped += 1 }
            if hi > 0 { saturation += (hi-lo)/hi }
        }
        var edges = 0.0
        for y in 0..<(height-1) {
            for x in 0..<(width-1) {
                let i = y*width+x
                edges += abs(luma[i]-luma[i+1]) + abs(luma[i]-luma[i+width])
            }
        }
        return Metrics(clipped: Double(clipped)/Double(luma.count),
                       detail: edges / Double((width-1)*(height-1)*2),
                       channelClipping: Double(channelClipped)/Double(luma.count),
                       saturation: saturation/Double(luma.count))
    }

    private static func aesthetic(_ image: CGImage) -> Float? {
        guard #available(iOS 18, macOS 15, *) else { return nil }
        let request = VNCalculateImageAestheticsScoresRequest()
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            guard let result = request.results?.first, !result.isUtility else { return nil }
            return result.overallScore
        } catch { return nil }
    }

    // Compara con el aspecto calibrado a la intensidad solicitada.
    private static func colorDistance(_ a: CGImage, _ b: CGImage) -> Double? {
        let side = 96
        func pixels(_ image: CGImage) -> [UInt8]? {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: side, height: side,
                    bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  let data = context.data else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
            return Array(UnsafeBufferPointer(start: bytes, count: side * side * 4))
        }
        guard let x = pixels(a), let y = pixels(b) else { return nil }
        var distance = 0.0
        for i in stride(from: 0, to: x.count, by: 4) {
            distance += abs(Double(x[i])-Double(y[i])) + abs(Double(x[i+1])-Double(y[i+1]))
                + abs(Double(x[i+2])-Double(y[i+2]))
        }
        return distance / Double(side * side * 3 * 255)
    }

    static func evaluate(original: CGImage, candidate: CGImage, styleReference: CGImage? = nil) -> Report {
        guard let a = sample(original), let b = sample(candidate),
              let before = metrics(a), let after = metrics(b) else {
            return Report(accepted: false, visionUsed: false, reasons: ["No se pudo medir la imagen."])
        }
        let originalScore = aesthetic(a), candidateScore = aesthetic(b)
        let visionUsed = originalScore != nil && candidateScore != nil
        var reasons: [String] = []
        if after.clipped - before.clipped > 0.035 {
            reasons.append("Se pierden luces o sombras.")
        }
        if after.channelClipping - before.channelClipping > 0.04 {
            reasons.append("Aumenta el recorte de canales de color.")
        }
        if after.saturation - before.saturation > 0.22 {
            reasons.append("La saturación aumenta demasiado.")
        }
        if before.detail > 0.012 && after.detail < before.detail * 0.70 {
            reasons.append("Se pierde demasiado detalle.")
        }
        // Vision scores are informational. They do not establish fidelity to a film reference.
        if let styleReference {
            if let distance = colorDistance(candidate, styleReference) {
                if distance > 0.075 {
                    reasons.append("El color se aleja del estilo calibrado.")
                }
            } else {
                reasons.append("No se pudo comprobar el color del estilo.")
            }
        }
        return Report(accepted: reasons.isEmpty, visionUsed: visionUsed, reasons: reasons)
    }
}

extension QualityReview {
    struct Preview: @unchecked Sendable {
        let image: CGImage?
        let original: CGImage
        let recipe: EditRecipe
        let report: Report
    }

    static func render(_ data: Data, recipe: EditRecipe, size: Int, profile: AdaptiveProfile) throws -> Preview {
        var originalRecipe = EditRecipe(intensity: 0)
        originalRecipe.crop = recipe.crop
        let original = try PhotoFilter.preview(data, recipe: originalRecipe, maxPixelSize: size)
        var last = Report(accepted: false, visionUsed: false, reasons: ["No se pudo revisar la imagen."])
        let factors = (recipe.lightroom == nil && recipe.style == .unfiltered) || recipe.intensity == 0 ? [1.0] : [1.0, 0.85, 0.70]
        for factor in factors {
            try Task.checkCancellation()
            var effective = recipe
            effective.intensity = recipe.intensity * factor
            let image = try PhotoFilter.preview(data, recipe: effective, maxPixelSize: size, profile: profile)
            last = evaluate(original: original, candidate: image)
            if last.accepted {
                return Preview(image: image, original: original, recipe: effective, report: last)
            }
        }
        return Preview(image: nil, original: original, recipe: recipe, report: last)
    }
}


// Serializa las miniaturas visibles para limitar el consumo de memoria.
actor ReviewedThumbnailRenderer {
    static let shared = ReviewedThumbnailRenderer()

    func render(_ data: Data, style: PhotoStyle, profile: AdaptiveProfile) throws -> CGImage? {
        try Task.checkCancellation()
        return try QualityReview.render(data, recipe: EditRecipe(style: style),
                                        size: 512, profile: profile).image
    }
}
