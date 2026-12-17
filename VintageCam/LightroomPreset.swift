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

private final class PresetXMLReader: NSObject, XMLParserDelegate {
    var fields: [String: String] = [:]
    var curves: [String: [Double]] = [:]
    var name: String?
    private var stack: [String] = []
    private var buffer = ""

    private func local(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String]) {
        stack.append(elementName)
        buffer = ""
        for (key, value) in attributes where key.hasPrefix("crs:") {
            fields[local(key)] = value
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = local(elementName)
        if key == "li", let parent = stack.reversed().map(local).first(where: { LightroomPreset.curveKeys.contains($0) }) {
            let parts = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if parts.count == 2 { curves[parent, default: []].append(contentsOf: parts) }
        } else if key == "li", stack.map(local).contains("Name"), !text.isEmpty {
            if name == nil || name!.isEmpty { name = text }
        } else if elementName.hasPrefix("crs:"), !text.isEmpty {
            if key == "Name" { name = text } else { fields[key] = text }
        }
        if !stack.isEmpty { stack.removeLast() }
        buffer = ""
    }
}

enum LightroomRenderer {
    private static let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = clamp((x-a)/(b-a))
        return t*t*(3-2*t)
    }
    private static func encode(_ x: Double) -> Double {
        x <= 0.0031308 ? x*12.92 : 1.055*pow(x, 1/2.4)-0.055
    }
    private static func linear(_ x: Double) -> Float {
        let v = clamp(x)
        return Float(v <= 0.04045 ? v/12.92 : pow((v+0.055)/1.055, 2.4))
    }
    private static func curve(_ x: Double, _ points: [Double]?) -> Double {
        guard let points, points.count >= 4 else { return x }
        var pairs: [(Double, Double)] = []
        for i in stride(from: 0, to: points.count-1, by: 2) {
            pairs.append((points[i]/255, points[i+1]/255))
        }
        pairs.sort { $0.0 < $1.0 }
        if x <= pairs[0].0 { return pairs[0].1 }
        for i in 1..<pairs.count where x <= pairs[i].0 {
            let a = pairs[i-1], b = pairs[i]
            let t = (x-a.0)/max(0.00001, b.0-a.0)
            return a.1 + t*(b.1-a.1)
        }
        return pairs[pairs.count-1].1
    }

    private static func cube(_ preset: LightroomPreset) -> Data {
        let signature = preset.values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
        let curves = preset.curves.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
        let key = (signature + "|" + curves) as NSString
        if let data = cache.object(forKey: key) { return data as Data }
        let v = preset.values
        func value(_ key: String) -> Double { min(100, max(-100, v[key] ?? 0))/100 }
        let centers = [0.0, 30, 60, 120, 180, 240, 280, 320]
        let widths = [24.0, 22, 26, 40, 34, 36, 27, 25]
        let n = 33
        var rgba: [Float] = []
        rgba.reserveCapacity(n*n*n*4)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            var rgb = [encode(Double(r)/32), encode(Double(g)/32), encode(Double(b)/32)]
            let hi = rgb.max()!, lo = rgb.min()!, chroma = hi-lo
            var hue = 0.0
            if chroma > 0.00001 {
                if hi == rgb[0] { hue = 60*((rgb[1]-rgb[2])/chroma).truncatingRemainder(dividingBy: 6) }
                else if hi == rgb[1] { hue = 60*((rgb[2]-rgb[0])/chroma+2) }
                else { hue = 60*((rgb[0]-rgb[1])/chroma+4) }
                if hue < 0 { hue += 360 }
            }
            var weights = [Double](repeating: 0, count: 8)
            for i in 0..<8 {
                let d = abs(hue-centers[i])
                let distance = min(d, 360-d)
                weights[i] = exp(-0.5*pow(distance/widths[i], 2))
            }
            let total = max(0.00001, weights.reduce(0,+))
            var hueShift = 0.0, satShift = 0.0, lumShift = 0.0
            for i in 0..<8 {
                let w = weights[i]/total, color = LightroomPreset.colors[i]
                hueShift += w*value("HueAdjustment"+color)*25
                satShift += w*value("SaturationAdjustment"+color)
                lumShift += w*value("LuminanceAdjustment"+color)*0.18
            }
            let saturation = hi > 0 ? chroma/hi : 0
            let sat = preset.values["ConvertToGrayscale"] == 1 ? 0 :
                clamp(saturation * (1 + value("Saturation") + value("Vibrance")*(1-saturation) + satShift))
            hue = (hue+hueShift+360).truncatingRemainder(dividingBy: 360)
            let h = hue/60, x = 1-abs(h.truncatingRemainder(dividingBy: 2)-1)
            let pure: [Double]
            switch Int(h) % 6 {
            case 0: pure = [1,x,0]
            case 1: pure = [x,1,0]
            case 2: pure = [0,1,x]
            case 3: pure = [0,x,1]
            case 4: pure = [x,0,1]
            default: pure = [1,0,x]
            }
            let originalY = 0.2126*rgb[0] + 0.7152*rgb[1] + 0.0722*rgb[2]
            rgb = pure.map { hi*(1-sat) + hi*sat*$0 }
            let mappedY = 0.2126*rgb[0] + 0.7152*rgb[1] + 0.0722*rgb[2]
            let shifted = rgb.map { $0 + originalY - mappedY }
            var gamut = 1.0
            for channel in shifted {
                if channel > 1 { gamut = min(gamut, (1-originalY)/max(0.00001,channel-originalY)) }
                if channel < 0 { gamut = min(gamut, originalY/max(0.00001,originalY-channel)) }
            }
            rgb = shifted.map { clamp(originalY + ($0-originalY)*gamut) }
            let y = 0.2126*rgb[0] + 0.7152*rgb[1] + 0.0722*rgb[2]
            let shadow = 1-smooth(0.02,0.52,y), light = smooth(0.48,0.98,y)
            let contrast = value("Contrast2012")*0.55*(y-0.5)*sin(.pi*clamp(y))
            let tone = contrast + value("Shadows2012")*0.20*shadow + value("Highlights2012")*0.20*light
                + value("Whites2012")*0.10*pow(clamp(y), 4) + value("Blacks2012")*0.10*pow(1-clamp(y), 4)
                + lumShift*min(1, saturation*3)
            let channels = ["Red", "Green", "Blue"]
            for i in 0..<3 {
                let mapped = curve(clamp(rgb[i]+tone), preset.curves["ToneCurvePV2012"])
                let channel = curve(mapped, preset.curves["ToneCurvePV2012"+channels[i]])
                rgba.append(linear(channel))
            }
            rgba.append(1)
        } } }
        let data = rgba.withUnsafeBytes { Data($0) }
        cache.setObject(data as NSData, forKey: key, cost: data.count)
        return data
    }

    static func apply(_ input: CIImage, preset: LightroomPreset, intensity: Double,
                      grain: Double, textureScale: CGFloat) -> CIImage {
        let amount = clamp(intensity)
        guard amount > 0, let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { return input }
        let extent = input.extent, v = preset.values
        var image = input
        if let exposure = v["Exposure2012"] {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: min(5,max(-5,exposure))])
        }
        let temperature = min(1,max(-1,(v["IncrementalTemperature"] ?? 0)/100))*0.12
        let tint = min(1,max(-1,(v["IncrementalTint"] ?? 0)/100))*0.06
        if temperature != 0 || tint != 0 {
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1+temperature+tint/2, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1-tint, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1-temperature+tint/2, w: 0)])
        }
        image = image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": 33, "inputCubeData": cube(preset), "inputColorSpace": space,
            "inputExtrapolate": true]).cropped(to: extent)
        if let vignette = v["PostCropVignetteAmount"], vignette < 0 {
            image = image.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: min(2, -vignette/65),
                kCIInputRadiusKey: min(extent.width,extent.height)*0.75]).cropped(to: extent)
        }
        if let a = v["GrainAmount"], a > 0 {
            let size = CGFloat(0.65 + (min(100,max(0,v["GrainSize"] ?? 25)) / 100))
            image = FilmOptics.grain(image, amount: min(0.08,a/100*0.065)*max(0,min(2,grain)),
                                     size: size, pixelScale: textureScale)
        }
        if amount == 1 { return image }
        return input.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: image, kCIInputTimeKey: amount]).cropped(to: extent)
    }
}
