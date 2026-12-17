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

enum PhotoStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case originalVintage, softPortrait, goldenHour, pastelGarden, cocoa, roseFilm
    case cinemaTeal, nightCity, compactFlash, polaroid600, airyCream, faded2000, silverMono, noir, unfiltered
    case golden35, porcelain, nightFlash, instantSoft, chrome80, muted400, tokyoNight, sundayFilm, silverGrain, editorial160

    var id: String { rawValue }
    var supportsAdaptive: Bool { self != .unfiltered }
    var name: String {
        switch self {
        case .unfiltered: return "Sin filtro"
        case .originalVintage: return "Vintage original"
        case .softPortrait: return "Retrato suave"
        case .goldenHour: return "Luz dorada"
        case .pastelGarden: return "Jardín pastel"
        case .cocoa: return "Café"
        case .roseFilm: return "Rosa película"
        case .cinemaTeal: return "Cine turquesa"
        case .nightCity: return "Noche urbana"
        case .compactFlash: return "Cámara compacta"
        case .polaroid600: return "Polaroid 600"
        case .airyCream: return "Crema luminosa"
        case .faded2000: return "Retro 2000"
        case .silverMono: return "Plata B&N"
        case .noir: return "Noir B&N"
        case .golden35: return "Golden 35"
        case .porcelain: return "Porcelain"
        case .nightFlash: return "Night Flash"
        case .instantSoft: return "Instant Soft"
        case .chrome80: return "Chrome 80"
        case .muted400: return "Muted 400"
        case .tokyoNight: return "Tokyo Night"
        case .sundayFilm: return "Sunday Film"
        case .silverGrain: return "Silver Grain"
        case .editorial160: return "Editorial 160"
        }
    }
    var description: String {
        switch self {
        case .unfiltered: return "Conserva los colores de la imagen."
        case .originalVintage: return "Cálido, grano fino y negros suaves."
        case .softPortrait: return "Piel cálida y contraste delicado."
        case .goldenHour: return "Ámbar y luz cálida para viajes y atardeceres."
        case .pastelGarden: return "Verdes suaves y colores pastel."
        case .cocoa: return "Marrones profundos y color apagado."
        case .roseFilm: return "Un matiz rosa suave y grano fino."
        case .cinemaTeal: return "Sombras azul verdoso y luces cálidas."
        case .nightCity: return "Azules fríos y contraste marcado."
        case .compactFlash: return "Color directo y contraste de cámara compacta."
        case .polaroid600: return "Color instantáneo cálido, sombras suaves y luz cremosa."
        case .airyCream: return "Luminosidad suave y blancos crema."
        case .faded2000: return "Color nostálgico, grano y negros levantados."
        case .silverMono: return "Blanco y negro con tonos medios suaves."
        case .noir: return "Blanco y negro intenso y viñeta marcada."
        case .golden35: return "Ámbar luminoso, piel natural y sombras profundas."
        case .porcelain: return "Retrato suave, blancos limpios y textura delicada."
        case .nightFlash: return "Flash directo, negros firmes y luces cálidas."
        case .instantSoft: return "Pasteles instantáneos con luces cremosas."
        case .chrome80: return "Color intenso, sombras profundas y luces claras."
        case .muted400: return "Color discreto y negros suaves con detalle."
        case .tokyoNight: return "Azules fríos y neones magenta en las luces."
        case .sundayFilm: return "Calidez suave para fotos cotidianas."
        case .silverGrain: return "Blanco y negro con grano marcado y medios ricos."
        case .editorial160: return "Retrato editorial limpio y contraste delicado."
        }
    }
    // Colores de muestra mientras se prepara la miniatura de la foto.
    var swatch: UInt32 {
        switch self {
        case .unfiltered: return 0xB6B6B6
        case .originalVintage: return 0xA56E48
        case .softPortrait: return 0xD4A18A
        case .goldenHour: return 0xDA963C
        case .pastelGarden: return 0x9BBE91
        case .cocoa: return 0x704632
        case .roseFilm: return 0xD48B9F
        case .cinemaTeal: return 0x368B89
        case .nightCity: return 0x385475
        case .compactFlash: return 0xA79072
        case .polaroid600: return 0xC08B5E
        case .airyCream: return 0xE4D2B1
        case .faded2000: return 0xB69980
        case .silverMono: return 0x999999
        case .noir: return 0x343434
        case .golden35: return 0xBD7840
        case .porcelain: return 0xD5B4A9
        case .nightFlash: return 0x735754
        case .instantSoft: return 0xD5B7A0
        case .chrome80: return 0x45899A
        case .muted400: return 0x8F8978
        case .tokyoNight: return 0x605A91
        case .sundayFilm: return 0xC29263
        case .silverGrain: return 0x888888
        case .editorial160: return 0xB3A295
        }
    }

}
