import CoreImage
import Foundation

// Respuestas cromáticas digitales inspiradas en película, expresadas en sRGB.
enum FilmEmulsion {
    private struct RGB {
        var r: Double
        var g: Double
        var b: Double
        var luma: Double { 0.2126*r + 0.7152*g + 0.0722*b }
    }

    private struct Stock {
        let curve: [Double]
        let shadows: RGB
        let lights: RGB
        let saturation: Double
        let skin: Double
        let green: Double
        let blue: Double
        let greenShift: Double
        let blueShift: Double
        let grain: Double
        var shadowChroma: Double = -0.08
        var highlightChroma: Double = -0.10
        var redResponse: Double = 1
        var yellowResponse: Double = 1
        var cyanResponse: Double = 1
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> RGB { RGB(r: r, g: g, b: b) }

    private static func baseStock(_ style: PhotoStyle) -> Stock? {
        let soft = [0.025, 0.095, 0.23, 0.51, 0.79, 0.945, 0.985]
        let rich = [0.008, 0.065, 0.205, 0.50, 0.80, 0.955, 0.995]
        let faded = [0.055, 0.115, 0.25, 0.51, 0.77, 0.92, 0.975]
        func make(_ curve: [Double], _ shadow: RGB, _ light: RGB, _ sat: Double,
                  _ skin: Double, _ green: Double, _ blue: Double,
                  _ gs: Double, _ bs: Double, _ grain: Double) -> Stock {
            Stock(curve: curve, shadows: shadow, lights: light, saturation: sat,
                  skin: skin, green: green, blue: blue, greenShift: gs, blueShift: bs, grain: grain)
        }
        switch style {
        case .softPortrait:
            return make(soft, rgb(0.006,0.001,0.003), rgb(0.012,0.004,-0.006), 0.94, 1.03, 0.88, 0.92, -5, -3, 0.030)
        case .goldenHour:
            return make(rich, rgb(0.008,0.002,-0.007), rgb(0.030,0.012,-0.022), 1.06, 1.04, 0.95, 0.88, -7, -4, 0.028)
        case .pastelGarden:
            return make(soft, rgb(0.002,0.008,0.008), rgb(0.009,0.008,-0.002), 0.92, 1.01, 0.84, 0.96, 8, -4, 0.022)
        case .cocoa:
            return make(rich, rgb(0.013,0.003,-0.007), rgb(0.016,0.003,-0.012), 0.78, 1.00, 0.79, 0.82, -12, 3, 0.055)
        case .roseFilm:
            return make(faded, rgb(0.009,-0.002,0.008), rgb(0.017,0.002,0.006), 0.93, 1.03, 0.88, 0.96, -5, 4, 0.036)
        case .cinemaTeal:
            return make(rich, rgb(-0.014,0.010,0.015), rgb(0.023,0.009,-0.016), 1.02, 1.06, 0.88, 1.10, 4, -13, 0.040)
        case .nightCity:
            return make(rich, rgb(-0.010,0.001,0.018), rgb(0.008,0.002,0.012), 1.06, 1.00, 0.92, 1.15, 2, 8, 0.052)
        case .compactFlash:
            return make(rich, rgb(0.004,0.003,0.001), rgb(0.006,0.004,-0.004), 1.12, 1.02, 1.02, 1.04, -2, 0, 0.037)
        case .airyCream:
            return make(soft, rgb(0.008,0.004,0.000), rgb(0.012,0.008,-0.012), 0.86, 1.02, 0.91, 0.88, -4, -4, 0.018)
        case .faded2000:
            return make(faded, rgb(0.006,0.005,0.009), rgb(0.012,0.005,-0.008), 0.91, 1.00, 0.91, 0.94, -8, 5, 0.060)
        case .silverMono:
            return make(soft, rgb(0,0,0), rgb(0,0,0), 0, 1, 1, 1, 0, 0, 0.045)
        case .noir:
            return make(rich, rgb(0.002,0.002,0.002), rgb(0,0,0), 0, 1, 1, 1, 0, 0, 0.055)
        case .golden35:
            return make([0.009,0.066,0.204,0.505,0.796,0.945,0.985], rgb(0.010,0.003,-0.006), rgb(0.025,0.010,-0.016), 1.04, 1.01, 0.92, 0.90, -8, -5, 0.038)
        case .porcelain:
            return make([0.028,0.099,0.235,0.512,0.787,0.946,0.991], rgb(0.004,0.002,0.005), rgb(0.006,0.004,0.000), 0.90, 0.99, 0.86, 0.91, -3, -2, 0.022)
        case .nightFlash:
            return make([0.004,0.048,0.175,0.495,0.821,0.958,0.991], rgb(0.004,-0.002,0.007), rgb(0.018,0.006,-0.009), 1.07, 1.01, 0.94, 1.06, -2, 4, 0.060)
        case .instantSoft:
            return make([0.039,0.115,0.253,0.517,0.782,0.929,0.973], rgb(0.008,0.004,0.006), rgb(0.014,0.008,-0.006), 0.88, 1.02, 0.90, 0.94, 6, -4, 0.034)
        case .chrome80:
            return make([0.004,0.055,0.192,0.493,0.816,0.963,0.997], rgb(-0.004,0.002,0.007), rgb(0.006,0.004,-0.004), 1.20, 1.01, 1.08, 1.12, -4, -6, 0.024)
        case .muted400:
            return make([0.029,0.104,0.242,0.505,0.774,0.935,0.988], rgb(0.004,0.006,0.007), rgb(0.006,0.003,-0.002), 0.80, 1.00, 0.84, 0.88, -9, 3, 0.048)
        case .tokyoNight:
            return make([0.006,0.060,0.190,0.494,0.807,0.956,0.992], rgb(-0.012,-0.001,0.018), rgb(0.015,-0.004,0.013), 1.13, 1.00, 0.89, 1.14, 3, 9, 0.052)
        case .sundayFilm:
            return make([0.020,0.089,0.224,0.510,0.790,0.943,0.985], rgb(0.008,0.004,-0.003), rgb(0.017,0.008,-0.011), 0.97, 1.02, 0.92, 0.93, -6, -4, 0.035)
        case .silverGrain:
            return make([0.014,0.075,0.212,0.505,0.807,0.959,0.993], rgb(0,0,0), rgb(0,0,0), 0, 1, 1, 1, 0, 0, 0.080)
        case .editorial160:
            return make([0.019,0.090,0.225,0.507,0.789,0.952,0.994], rgb(0.003,0.003,0.005), rgb(0.007,0.004,-0.004), 0.92, 1.00, 0.89, 0.92, -4, -2, 0.019)
        default: return nil
        }
    }

    private static func stock(_ style: PhotoStyle) -> Stock? {
        guard var s = baseStock(style) else { return nil }
        // La cromaticidad cambia con la exposición y con la familia de color.
        switch style {
        case .chrome80: s.shadowChroma = -0.16; s.highlightChroma = 0.01; s.redResponse = 1.10; s.cyanResponse = 1.12
        case .golden35, .goldenHour: s.shadowChroma = -0.14; s.highlightChroma = -0.08; s.yellowResponse = 1.08
        case .porcelain, .editorial160, .softPortrait: s.shadowChroma = -0.12; s.highlightChroma = -0.16; s.redResponse = 0.96
        case .tokyoNight, .nightCity: s.shadowChroma = 0.08; s.highlightChroma = -0.12; s.cyanResponse = 1.10
        case .instantSoft, .polaroid600: s.shadowChroma = -0.10; s.highlightChroma = -0.15
        default: break
        }
        return s
    }

    private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = clamp((x-a)/(b-a))
        return t*t*(3-2*t)
    }
    private static func encode(_ x: Double) -> Double {
        x <= 0.0031308 ? 12.92*x : 1.055*pow(x, 1/2.4)-0.055
    }
    private static func linear(_ x: Double) -> Float {
        let v = clamp(x)
        return Float(v <= 0.04045 ? v/12.92 : pow((v+0.055)/1.055, 2.4))
    }

    private static func tone(_ x: Double, _ y: [Double]) -> Double {
        let knots = [0.0, 0.08, 0.22, 0.5, 0.78, 0.94, 1.0]
        let v = clamp(x)
        let i = min(5, (0..<6).first { v <= knots[$0+1] } ?? 5)
        func slope(_ j: Int) -> Double {
            if j == 0 { return (y[1]-y[0])/(knots[1]-knots[0]) }
            if j == 6 { return (y[6]-y[5])/(knots[6]-knots[5]) }
            let a = (y[j]-y[j-1])/(knots[j]-knots[j-1])
            let b = (y[j+1]-y[j])/(knots[j+1]-knots[j])
            return a*b <= 0 ? 0 : 2*a*b/(a+b)
        }
        let width = knots[i+1]-knots[i], t = (v-knots[i])/width
        let t2 = t*t, t3 = t2*t
        return (2*t3-3*t2+1)*y[i] + (t3-2*t2+t)*width*slope(i)
            + (-2*t3+3*t2)*y[i+1] + (t3-t2)*width*slope(i+1)
    }

    private static func hueWeight(_ hue: Double, _ center: Double, _ width: Double) -> Double {
        let d = abs(hue-center).truncatingRemainder(dividingBy: 360)
        let distance = min(d, 360-d)
        return exp(-0.5*pow(distance/width, 2))
    }

    private static func develop(_ c: RGB, _ s: Stock) -> RGB {
        let hi = max(c.r, max(c.g,c.b)), lo = min(c.r, min(c.g,c.b)), chroma = hi-lo
        var hue = 0.0
        if chroma > 0.00001 {
            if hi == c.r { hue = 60*((c.g-c.b)/chroma).truncatingRemainder(dividingBy: 6) }
            else if hi == c.g { hue = 60*((c.b-c.r)/chroma+2) }
            else { hue = 60*((c.r-c.g)/chroma+4) }
            if hue < 0 { hue += 360 }
        }
        let skin = hueWeight(hue, 32, 24), green = hueWeight(hue, 115, 32)
        let blue = hueWeight(hue, 225, 38)
        let red = hueWeight(hue, 0, 21), yellow = hueWeight(hue, 55, 20), cyan = hueWeight(hue, 185, 25)
        let exposureChroma = 1 + s.shadowChroma * (1 - smooth(0.06, 0.46, c.luma)) + s.highlightChroma * smooth(0.60, 0.98, c.luma)
        let hueChroma = 1 + (s.skin - 1) * skin + (s.green - 1) * green + (s.blue - 1) * blue
        let colorResponse = (s.redResponse - 1) * red + (s.yellowResponse - 1) * yellow + (s.cyanResponse - 1) * cyan
        let sat = s.saturation * exposureChroma * (hueChroma + colorResponse)
        hue = (hue + s.greenShift*green + s.blueShift*blue + 360).truncatingRemainder(dividingBy: 360)
        let h = hue/60, x = 1-abs(h.truncatingRemainder(dividingBy: 2)-1)
        let pure: RGB
        switch Int(h) % 6 {
        case 0: pure = rgb(1,x,0)
        case 1: pure = rgb(x,1,0)
        case 2: pure = rgb(0,1,x)
        case 3: pure = rgb(0,x,1)
        case 4: pure = rgb(x,0,1)
        default: pure = rgb(1,0,x)
        }
        let y = tone(c.luma, s.curve)
        let shadow = 1-smooth(0.08, 0.52, c.luma), light = smooth(0.50, 0.96, c.luma)
        let scale = chroma*sat
        var out = rgb(y+scale*(pure.r-pure.luma)+shadow*s.shadows.r+light*s.lights.r,
                      y+scale*(pure.g-pure.luma)+shadow*s.shadows.g+light*s.lights.g,
                      y+scale*(pure.b-pure.luma)+shadow*s.shadows.b+light*s.lights.b)
        // Comprime los canales fuera de gama alrededor de la luminancia.
        let anchor = clamp(out.luma)
        var k = 1.0
        for v in [out.r, out.g, out.b] {
            if v > 1 { k = min(k, (1-anchor)/max(0.00001,v-anchor)) }
            if v < 0 { k = min(k, anchor/max(0.00001,anchor-v)) }
        }
        out = rgb(anchor+(out.r-anchor)*k, anchor+(out.g-anchor)*k, anchor+(out.b-anchor)*k)
        return out
    }

    private static let cache = NSCache<NSString, NSData>()

    static func cube(_ style: PhotoStyle) -> Data? {
        guard let s = stock(style) else { return nil }
        let key = style.rawValue as NSString
        let cube: Data
        if let stored = cache.object(forKey: key) {
            cube = stored as Data
        } else {
            let n = 33
            let values = (0..<n).map { encode(Double($0)/Double(n-1)) }
            var rgba = [Float]()
            rgba.reserveCapacity(n*n*n*4)
            for b in 0..<n {
                for g in 0..<n {
                    for r in 0..<n {
                        let c = develop(rgb(values[r], values[g], values[b]), s)
                        rgba.append(linear(c.r)); rgba.append(linear(c.g)); rgba.append(linear(c.b)); rgba.append(1)
                    }
                }
            }
            cube = rgba.withUnsafeBytes { Data($0) }
            cache.setObject(cube as NSData, forKey: key, cost: cube.count)
        }
        return cube
    }

    static func apply(_ image: CIImage, style: PhotoStyle) -> CIImage {
        guard let cube = cube(style), let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { return image }
        return image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": 33, "inputCubeData": cube,
            "inputColorSpace": space, "inputExtrapolate": true
        ]).cropped(to: image.extent)
    }

    static func grain(_ style: PhotoStyle) -> Double { stock(style)?.grain ?? 0 }
}

// Shared linear-sRGB adaptive transform. Quantized scene weights keep the cube cache bounded.
enum AdaptiveCube {
    private static let cache: NSCache<NSString, NSData> = {
        let c = NSCache<NSString, NSData>()
        c.totalCostLimit = 12 * 1024 * 1024
        return c
    }()
    private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x-a)/(b-a)))
        return t*t*(3-2*t)
    }
    static func weights(luma: Double, warmth: Double) -> (Int, Int, Int) {
        (Int(((1-smooth(0.18, 0.38, luma))*8).rounded()),
         Int((smooth(0.62, 0.85, luma)*8).rounded()),
         Int((smooth(0.12, 0.28, warmth)*8).rounded()))
    }
    static func make(_ base: Data, id: String, luma: Double, warmth: Double) -> Data {
        guard base.count == 33*33*33*4*MemoryLayout<Float>.size else { return base }
        let (d, b, w) = weights(luma: luma, warmth: warmth)
        guard d+b+w > 0 else { return base }
        let key = "\(id):\(d):\(b):\(w)" as NSString
        if let hit = cache.object(forKey: key) { return hit as Data }
        let strength = id == "originalVintage" ? 0.25 : 0.65
        let sat = 1 + strength * (-0.08*Double(d)/8 - 0.05*Double(w)/8 + 0.025*Double(b)/8)
        let warmthShift = strength * (0.006*Double(b)/8 - 0.004*Double(w)/8)
        var values = [Float](repeating: 0, count: 33*33*33*4)
        base.withUnsafeBytes { raw in
            for i in stride(from: 0, to: values.count, by: 4) {
                let r = Double(raw.loadUnaligned(fromByteOffset: i*4, as: Float.self))
                let g = Double(raw.loadUnaligned(fromByteOffset: (i+1)*4, as: Float.self))
                let b = Double(raw.loadUnaligned(fromByteOffset: (i+2)*4, as: Float.self))
                let y = min(1, max(0, 0.2126*r + 0.7152*g + 0.0722*b))
                let shift = warmthShift * 4*y*(1-y)
                let rr = y + (r-y)*sat + shift
                let gg = y + (g-y)*sat
                let bb = y + (b-y)*sat - shift
                var k = 1.0
                for v in [rr, gg, bb] {
                    if v > 1 { k = min(k, (1-y)/max(0.00001, v-y)) }
                    if v < 0 { k = min(k, y/max(0.00001, y-v)) }
                }
                values[i] = Float(y+(rr-y)*k)
                values[i+1] = Float(y+(gg-y)*k)
                values[i+2] = Float(y+(bb-y)*k)
                values[i+3] = 1
            }
        }
        let result = values.withUnsafeBytes { Data($0) }
        cache.setObject(result as NSData, forKey: key, cost: result.count)
        return result
    }
    static func apply(_ input: CIImage, base: Data, style: PhotoStyle, profile: AdaptiveProfile) -> CIImage {
        guard let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { return input }
        let data = make(base, id: style.rawValue, luma: profile.medianLuma, warmth: profile.meanWarmth)
        return input.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": 33, "inputCubeData": data, "inputColorSpace": space,
            "inputExtrapolate": true
        ]).cropped(to: input.extent)
    }
}
