import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case heif, jpeg
    var id: String { rawValue }
    var title: String { self == .heif ? "HEIF" : "JPEG" }
    var fileType: UTType { self == .heif ? .heic : .jpeg }
}

struct ExportOptions {
    var format: ExportFormat = .heif
    var preserveHDR = true
    var preserveMetadata = true
    var preserveLocation = false
    var socialOptimized = false
}

struct ExportedPhoto {
    let url: URL
    let format: ExportFormat
    let hdr: Bool
}

struct PhotoInfo {
    let width: Int
    let height: Int
    let hdr: Bool
}

enum PhotoFilter {
    enum Failure: LocalizedError {
        case decode, render, encode
        var errorDescription: String? {
            switch self {
            case .decode: return "No se pudo abrir la imagen."
            case .render: return "No se pudo procesar la imagen."
            case .encode: return "No se pudo exportar en ese formato. Prueba JPEG o desactiva HDR."
            }
        }
    }
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

    private struct Source {
        let image: CIImage
        let info: PhotoInfo
        let properties: [String: Any]
        let headroom: Float
        let type: String
    }

    private static func open(_ data: Data) throws -> Source {
        let readOptions: [CIImageOption: Any] = [
            .applyOrientationProperty: true, .expandToHDR: true, .cacheImmediately: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let raw = CIImage(data: data, options: readOptions),
              !raw.extent.isEmpty, !raw.extent.isInfinite else { throw Failure.decode }
        let properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        let width = Int(raw.extent.width.rounded()), height = Int(raw.extent.height.rounded())
        var headroom: Float = 0
        if #available(iOS 18, macOS 15, *) { headroom = raw.contentHeadroom }
        let appleMap = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
        var isoMap = false
        if #available(iOS 18, macOS 15, *) {
            isoMap = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
        }
        let hdr = headroom > 1.01 || appleMap || isoMap
        let extent = raw.extent
        let image = raw.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        return Source(image: image, info: PhotoInfo(width: width, height: height, hdr: hdr),
                      properties: properties, headroom: headroom > 1.01 ? headroom : (hdr ? 2 : 1),
                      type: (CGImageSourceGetType(source) as String?) ?? "")
    }

    static func info(_ data: Data) throws -> PhotoInfo { try open(data).info }

    static func analyze(_ data: Data) throws -> AdaptiveProfile {
        AdaptiveLook.analyze(try open(data).image)
    }

    static func grade(_ image: CIImage, recipe: EditRecipe, profile: AdaptiveProfile?,
                              textureScale: CGFloat? = nil) -> CIImage {
        var adaptation = profile ?? (recipe.style.supportsAdaptive && recipe.intensity > 0
            ? AdaptiveLook.analyze(image) : .fixed)
        if profile != nil { adaptation.mask?.crop = recipe.crop }
        if let preset = recipe.lightroom {
            let scale = textureScale ?? min(2.2, max(0.6, max(image.extent.width, image.extent.height)/3200))
            let result = LightroomRenderer.apply(image, preset: preset, intensity: recipe.intensity,
                                                 grain: recipe.settings.grain, textureScale: scale)
            return recipe.colorTools.apply(to: ImageEffects.apply(result, settings: recipe.settings))
        }
        let style = MetalGrade.apply(image, style: recipe.style, intensity: recipe.intensity,
                                     grain: recipe.settings.grain, adaptive: adaptation,
                                     textureScale: textureScale ?? min(2.2, max(0.6, max(image.extent.width, image.extent.height)/3200)))
        return recipe.colorTools.apply(to: ImageEffects.apply(style, settings: recipe.settings))
    }

    private static func toSDR(_ image: CIImage, headroom: Float) -> CIImage {
        guard headroom > 1.01 else { return image }
        if #available(iOS 18, macOS 15, *) {
            return image.applyingFilter("CIToneMapHeadroom", parameters: [
                "inputSourceHeadroom": headroom, "inputTargetHeadroom": 1]).cropped(to: image.extent)
        }
        // iOS 17 no dispone de CIToneMapHeadroom. Reducimos la señal extendida.
        let scale = CGFloat(1 / headroom)
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0)])
    }

    // Vista previa reducida, sin comprimir ni reservar un bitmap de tamaño completo.
    static func preview(_ data: Data, recipe: EditRecipe, maxPixelSize: Int = 1500, profile: AdaptiveProfile? = nil) throws -> CGImage {
        try autoreleasepool {
            let source = try open(data)
            let framed = recipe.crop.apply(to: source.image)
            let size = max(framed.extent.width, framed.extent.height)
            let scale = min(1, CGFloat(maxPixelSize) / max(1, size))
            let small = framed.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let adaptation = profile ?? (recipe.style.supportsAdaptive && recipe.intensity > 0
                ? AdaptiveLook.analyze(source.image) : .fixed)
            let textureScale = max(0.35, min(2.2, max(0.6, size/3200)) * scale)
            let image = grade(small, recipe: recipe, profile: adaptation, textureScale: textureScale)
            let headroom = source.info.hdr ? source.headroom * Float(pow(2, recipe.settings.exposure)) : 1
            let sdr = toSDR(image, headroom: headroom)
            guard let result = MetalGrade.context.createCGImage(sdr, from: sdr.extent.integral,
                                                                 format: .RGBA8, colorSpace: sRGB) else {
                throw Failure.render
            }
            return result
        }
    }

    // Solo se copian campos conocidos. Las notas privadas de la cámara se omiten.
    private static func metadata(_ properties: [String: Any], options: ExportOptions) -> [String: Any] {
        var output: [String: Any] = [kCGImagePropertyOrientation as String: 1]
        func selected(_ key: CFString, keys: [CFString]) {
            guard let dict = properties[key as String] as? [String: Any] else { return }
            let allowed = Set(keys.map { $0 as String })
            let filtered = dict.filter { allowed.contains($0.key) }
            if !filtered.isEmpty { output[key as String] = filtered }
        }
        if options.preserveMetadata {
            selected(kCGImagePropertyTIFFDictionary, keys: [
                kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFDateTime,
                kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright])
            selected(kCGImagePropertyExifDictionary, keys: [
                kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifDateTimeDigitized,
                kCGImagePropertyExifExposureTime, kCGImagePropertyExifFNumber,
                kCGImagePropertyExifISOSpeedRatings, kCGImagePropertyExifFocalLength,
                kCGImagePropertyExifExposureBiasValue, kCGImagePropertyExifFlash,
                kCGImagePropertyExifLensModel, kCGImagePropertyExifWhiteBalance])
        }
        if options.preserveLocation, let gps = properties[kCGImagePropertyGPSDictionary as String] {
            output[kCGImagePropertyGPSDictionary as String] = gps
        }
        return output
    }

    static func export(_ data: Data, recipe: EditRecipe, options: ExportOptions, profile: AdaptiveProfile? = nil) throws -> ExportedPhoto {
        try autoreleasepool {
            let source = try open(data)
            let hdr = source.info.hdr && options.preserveHDR && options.format == .heif
            let ext = options.format == .heif ? "heic" : "jpg"
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            do {
                let noFilter = recipe.colorTools == ColorTools() && ((recipe.lightroom == nil && recipe.style == .unfiltered) || recipe.intensity == 0)
                let sameType = UTType(source.type).map {
                    options.format == .jpeg ? $0.conforms(to: .jpeg) : ($0.conforms(to: .heic) || $0.conforms(to: .heif))
                } ?? false
                // El archivo original se conserva byte a byte si no hay cambios ni supresión de datos.
                if noFilter && recipe.settings == EditSettings() && recipe.crop.ratio == .original && !options.socialOptimized && sameType &&
                    options.preserveMetadata && options.preserveLocation &&
                    (!source.info.hdr || hdr) {
                    try data.write(to: url, options: .atomic)
                    return ExportedPhoto(url: url, format: options.format, hdr: source.info.hdr)
                }
                var image = grade(recipe.crop.apply(to: source.image), recipe: recipe, profile: profile)
                let headroom = source.info.hdr ? source.headroom * Float(pow(2, recipe.settings.exposure)) : 1
                if !hdr { image = toSDR(image, headroom: headroom) }
                if options.socialOptimized {
                    let scale = min(1, min(1080 / image.extent.width, 1920 / image.extent.height))
                    if scale < 1 {
                        image = image.applyingFilter("CILanczosScaleTransform", parameters: [
                            kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
                    }
                }
                image = image.settingProperties(metadata(source.properties, options: options))
                let qualityKey = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
                let encodeOptions: [CIImageRepresentationOption: Any] = [qualityKey: options.socialOptimized ? 0.92 : 0.98]
                if hdr {
                    guard let pq = CGColorSpace(name: CGColorSpace.itur_2100_PQ) else { throw Failure.encode }
                    try MetalGrade.context.writeHEIF10Representation(of: image, to: url,
                                                                     colorSpace: pq, options: encodeOptions)
                } else if options.format == .heif {
                    try MetalGrade.context.writeHEIFRepresentation(of: image, to: url, format: .RGBA8,
                                                                   colorSpace: p3, options: encodeOptions)
                } else {
                    try MetalGrade.context.writeJPEGRepresentation(of: image, to: url,
                                                                   colorSpace: sRGB, options: encodeOptions)
                }
                return ExportedPhoto(url: url, format: options.format, hdr: hdr)
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }
}
