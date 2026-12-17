import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum PhotoFilter {
    enum Failure: LocalizedError {
        case decode, render, encode
        var errorDescription: String? {
            switch self {
            case .decode: return "No se pudo abrir la imagen."
            case .render: return "No se pudo procesar la imagen."
            case .encode: return "No se pudo guardar el JPEG."
            }
        }
    }

    // Orientación EXIF y resolución original. JPEG sRGB de 8 bits.
    static func render(_ data: Data, strength: Double, preview: Bool, style: PhotoStyle = .originalVintage, maxPixelSize: Int? = nil, settings: EditSettings = EditSettings()) throws -> Data {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int else { throw Failure.decode }
            let size = min(maxPixelSize ?? (preview ? 1400 : max(width, height)), max(width, height))
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: size
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure.decode }
            let w = image.width, h = image.height
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space, bitmapInfo: info),
                  let data = ctx.data else { throw Failure.render }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let pixels = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
            let amount = Float(max(0, min(1, strength)))
            let accelerated = MetalGrade.apply(pixels, width: w, height: h, style: style,
                                                intensity: amount, grain: Float(settings.grain))
            if !accelerated {
                // Un fallo a mitad de un bloque puede haber modificado píxeles.
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            if style != .originalVintage {
                grade(pixels, width: w, height: h, amount: amount, recipe: style.recipe, grainScale: Float(settings.grain))
            } else {
            var seed: UInt32 = 123456789
            for y in 0..<h {
                let dy = (Float(y) / Float(h) - 0.5) * 2
                for x in 0..<w {
                    let k = (y * w + x) * 4
                    let r = Float(pixels[k]) / 255, g = Float(pixels[k+1]) / 255, b = Float(pixels[k+2]) / 255
                    let l = 0.2126*r + 0.7152*g + 0.0722*b
                    let mid = 1 - abs(2*l - 1)
                    seed ^= seed << 13
                    seed ^= seed >> 17
                    seed ^= seed << 5
                    let grain = (Float(seed & 65535) / 65535 - 0.5) * 0.040 * Float(settings.grain)
                    let dx = (Float(x) / Float(w) - 0.5) * 2
                    let edge = max(0, (dx*dx + dy*dy - 0.55) / 1.45)
                    let vignette = 1 - 0.06 * edge * edge
                    func channel(_ c: Float, _ lift: Float, _ warm: Float) -> UInt8 {
                        let muted = l + (c-l)*0.84
                        let faded = (muted*0.91 + lift + warm*(0.55 + 0.45*mid)) * vignette
                        let value = c + amount*(faded - c + grain)
                        return UInt8(max(0, min(255, Int(value*255 + 0.5))))
                    }
                    pixels[k] = channel(r, 0.047, 0.033)
                    pixels[k+1] = channel(g, 0.037, 0.010)
                    pixels[k+2] = channel(b, 0.029, -0.021)
                }
            }
            }
            }
            guard let base = ctx.makeImage() else { throw Failure.render }
            let result = try ImageEffects.apply(base, settings: settings, space: space)
            let output = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw Failure.encode
            }
            CGImageDestinationAddImage(writer, result, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
            guard CGImageDestinationFinalize(writer) else { throw Failure.encode }
            return output as Data
        }
    }

    private static func grade(_ pixels: UnsafeMutablePointer<UInt8>, width: Int, height: Int,
                              amount: Float, recipe p: PhotoStyle.Recipe, grainScale: Float) {
        var seed: UInt32 = 987654321
        for y in 0..<height {
            let dy = (Float(y) / Float(height) - 0.5) * 2
            for x in 0..<width {
                let k = (y * width + x) * 4
                let r = Float(pixels[k]) / 255, g = Float(pixels[k+1]) / 255, b = Float(pixels[k+2]) / 255
                let l = 0.2126*r + 0.7152*g + 0.0722*b
                let shadow = (1-l)*(1-l)
                let highlight = l*l
                let dx = (Float(x) / Float(width) - 0.5) * 2
                let edge = max(0, (dx*dx + dy*dy - 0.40) / 1.60)
                let v = 1 - p.vignette * edge * edge
                seed ^= seed << 13
                seed ^= seed >> 17
                seed ^= seed << 5
                let noise = (Float(seed & 65535) / 65535 - 0.5) * p.grain * grainScale
                let warm = p.warmth * (0.55 + 0.45*l)
                func channel(_ c: Float, _ cast: Float) -> UInt8 {
                    let sat = l + (c-l)*p.saturation
                    let toned = (((sat*p.exposure - 0.5)*p.contrast + 0.5 + p.lift + cast)*v) + noise
                    let out = c + amount*(toned-c)
                    return UInt8(max(0, min(255, Int(out*255 + 0.5))))
                }
                pixels[k] = channel(r, warm + p.tint*0.5 - p.shadowTeal*shadow + p.highlightGold*highlight)
                pixels[k+1] = channel(g, p.shadowTeal*shadow*0.35 - p.tint*0.5 + p.highlightGold*highlight*0.4)
                pixels[k+2] = channel(b, -warm + p.tint*0.5 + p.shadowTeal*shadow*0.5 - p.highlightGold*highlight)
            }
        }
    }

}

enum PhotoStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case originalVintage, softPortrait, goldenHour, pastelGarden, cocoa, roseFilm
    case cinemaTeal, nightCity, compactFlash, airyCream, faded2000, silverMono, noir

    var id: String { rawValue }
    var name: String {
        switch self {
        case .originalVintage: return "Vintage original"
        case .softPortrait: return "Retrato suave"
        case .goldenHour: return "Luz dorada"
        case .pastelGarden: return "Jardín pastel"
        case .cocoa: return "Café"
        case .roseFilm: return "Rosa película"
        case .cinemaTeal: return "Cine turquesa"
        case .nightCity: return "Noche urbana"
        case .compactFlash: return "Cámara compacta"
        case .airyCream: return "Crema luminosa"
        case .faded2000: return "Retro 2000"
        case .silverMono: return "Plata B&N"
        case .noir: return "Noir B&N"
        }
    }
    var description: String {
        switch self {
        case .originalVintage: return "Cálido, grano fino y negros suaves."
        case .softPortrait: return "Piel cálida y contraste delicado."
        case .goldenHour: return "Ámbar y luz cálida para viajes y atardeceres."
        case .pastelGarden: return "Verdes suaves y colores pastel."
        case .cocoa: return "Marrones profundos y color apagado."
        case .roseFilm: return "Un matiz rosa suave y grano fino."
        case .cinemaTeal: return "Sombras azul verdoso y luces cálidas."
        case .nightCity: return "Azules fríos y contraste marcado."
        case .compactFlash: return "Color directo y contraste de cámara compacta."
        case .airyCream: return "Luminosidad suave y blancos crema."
        case .faded2000: return "Color nostálgico, grano y negros levantados."
        case .silverMono: return "Blanco y negro con tonos medios suaves."
        case .noir: return "Blanco y negro intenso y viñeta marcada."
        }
    }
    // Colores de muestra mientras se prepara la miniatura de la foto.
    var swatch: UInt32 {
        switch self {
        case .originalVintage: return 0xA56E48
        case .softPortrait: return 0xD4A18A
        case .goldenHour: return 0xDA963C
        case .pastelGarden: return 0x9BBE91
        case .cocoa: return 0x704632
        case .roseFilm: return 0xD48B9F
        case .cinemaTeal: return 0x368B89
        case .nightCity: return 0x385475
        case .compactFlash: return 0xA79072
        case .airyCream: return 0xE4D2B1
        case .faded2000: return 0xB69980
        case .silverMono: return 0x999999
        case .noir: return 0x343434
        }
    }

    struct Recipe {
        var saturation: Float = 1
        var contrast: Float = 1
        var lift: Float = 0
        var exposure: Float = 1
        var warmth: Float = 0
        var tint: Float = 0
        var shadowTeal: Float = 0
        var highlightGold: Float = 0
        var grain: Float = 0
        var vignette: Float = 0
    }
    var recipe: Recipe {
        switch self {
        case .originalVintage: return Recipe()
        case .softPortrait: return Recipe(saturation: 0.91, contrast: 0.94, lift: 0.025, warmth: 0.026, grain: 0.018, vignette: 0.025)
        case .goldenHour: return Recipe(saturation: 1.10, contrast: 1.04, exposure: 1.025, warmth: 0.065, highlightGold: 0.035, grain: 0.014, vignette: 0.03)
        case .pastelGarden: return Recipe(saturation: 0.82, contrast: 0.88, lift: 0.045, exposure: 1.045, tint: 0.008, grain: 0.012)
        case .cocoa: return Recipe(saturation: 0.76, contrast: 1.12, lift: 0.012, warmth: 0.045, grain: 0.038, vignette: 0.09)
        case .roseFilm: return Recipe(saturation: 0.93, contrast: 0.94, lift: 0.035, warmth: 0.012, tint: 0.025, grain: 0.026, vignette: 0.03)
        case .cinemaTeal: return Recipe(saturation: 0.92, contrast: 1.15, shadowTeal: 0.065, highlightGold: 0.045, grain: 0.021, vignette: 0.08)
        case .nightCity: return Recipe(saturation: 1.05, contrast: 1.18, exposure: 0.94, warmth: -0.038, tint: 0.012, shadowTeal: 0.025, grain: 0.028, vignette: 0.10)
        case .compactFlash: return Recipe(saturation: 1.13, contrast: 1.13, exposure: 1.015, warmth: 0.012, grain: 0.027, vignette: 0.13)
        case .airyCream: return Recipe(saturation: 0.86, contrast: 0.91, lift: 0.025, exposure: 1.055, warmth: 0.032, grain: 0.009)
        case .faded2000: return Recipe(saturation: 0.88, contrast: 0.86, lift: 0.055, warmth: 0.023, tint: 0.009, grain: 0.046, vignette: 0.07)
        case .silverMono: return Recipe(saturation: 0, contrast: 1.02, lift: 0.022, grain: 0.035, vignette: 0.04)
        case .noir: return Recipe(saturation: 0, contrast: 1.40, grain: 0.043, vignette: 0.16)
        }
    }
}
