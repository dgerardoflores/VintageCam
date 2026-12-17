import Foundation
import CoreImage
import ImageIO
#if canImport(FoundationXML)
import FoundationXML
#endif

struct LightroomPreset: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var values: [String: Double]
    var curves: [String: [Double]]
    var unsupported: [String]

    enum ImportError: LocalizedError {
        case tooLarge, noSettings, invalid
        var errorDescription: String? {
            switch self {
            case .tooLarge: return "El archivo supera el límite de importación de 200 MB."
            case .noSettings: return "No se encontraron ajustes Lightroom compatibles en el archivo."
            case .invalid: return "No se pudo leer el archivo XMP o sus metadatos."
            }
        }
    }

    static let colors = ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"]
    static let curveKeys = ["ToneCurvePV2012", "ToneCurvePV2012Red", "ToneCurvePV2012Green", "ToneCurvePV2012Blue"]
    static let scalarKeys: Set<String> = {
        var keys: Set<String> = ["Exposure2012", "Contrast2012", "Highlights2012", "Shadows2012",
            "Whites2012", "Blacks2012", "Saturation", "Vibrance", "IncrementalTemperature",
            "IncrementalTint", "GrainAmount", "GrainSize", "PostCropVignetteAmount", "ConvertToGrayscale"]
        for color in colors {
            for group in ["HueAdjustment", "SaturationAdjustment", "LuminanceAdjustment"] {
                keys.insert(group + color)
            }
        }
        return keys
    }()

    static func read(_ url: URL) throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 200 * 1024 * 1024 else { throw ImportError.tooLarge }
        let ext = url.pathExtension.lowercased()
        let xml: Data
        if ext == "xmp" {
            xml = try Data(contentsOf: url)
        } else if ["dng", "heic", "heif", "jpg", "jpeg", "tif", "tiff"].contains(ext) {
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
               let packet = CGImageMetadataCreateXMPData(metadata, nil) {
                let data = packet as Data
                if let parsed = try? parse(data, fallbackName: url.deletingPathExtension().lastPathComponent) {
                    return parsed
                }
            }
            // Algunos DNG guardan el paquete XMP directamente dentro del contenedor TIFF.
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard let start = data.range(of: Data("<x:xmpmeta".utf8)),
                  let end = data.range(of: Data("</x:xmpmeta>".utf8), in: start.lowerBound..<data.endIndex),
                  end.upperBound - start.lowerBound <= 8 * 1024 * 1024 else { throw ImportError.noSettings }
            xml = data.subdata(in: start.lowerBound..<end.upperBound)
        } else { throw ImportError.invalid }
        return try parse(xml, fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    static func parse(_ data: Data, fallbackName: String) throws -> Self {
        guard data.count <= 8 * 1024 * 1024, data.range(of: Data("<!DOCTYPE".utf8)) == nil else { throw ImportError.invalid }
        let delegate = PresetXMLReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw ImportError.invalid }
        var values: [String: Double] = [:]
        for (key, text) in delegate.fields {
            if scalarKeys.contains(key) {
                if key == "ConvertToGrayscale" {
                    values[key] = ["true", "1"].contains(text.lowercased()) ? 1 : 0
                } else if let number = Double(text), number.isFinite {
                    values[key] = min(10000, max(-10000, number))
                }
            }
        }
        let curves = delegate.curves.filter { _, points in
            points.count >= 4 && points.count % 2 == 0 && points.allSatisfy { $0.isFinite && (0...255).contains($0) }
        }
        guard !values.isEmpty || !curves.isEmpty else { throw ImportError.noSettings }
        let ignored: Set<String> = ["Version", "ProcessVersion", "HasSettings", "AlreadyApplied",
            "ToneCurveName2012", "ToneCurveName", "PresetType", "UUID", "SupportsAmount", "SupportsColor",
            "SupportsMonochrome", "SupportsNormalDynamicRange", "SupportsHighDynamicRange",
            "SupportsSceneReferred", "SupportsOutputReferred", "CameraRawVersion", "Name", "Group"]
        let unsupported = Set(delegate.fields.keys).subtracting(scalarKeys).subtracting(curveKeys)
            .subtracting(ignored).sorted()
        let name = delegate.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(name: (name?.isEmpty == false ? name! : fallbackName), values: values,
                    curves: curves, unsupported: unsupported)
    }
}
