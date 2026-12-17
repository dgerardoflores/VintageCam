import CoreImage
import Foundation

enum SocialRatio: String, CaseIterable, Codable, Identifiable, Sendable {
    case original, portrait, square, story
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Original"
        case .portrait: return "4:5"
        case .square: return "1:1"
        case .story: return "9:16"
        }
    }
    var aspect: CGFloat? {
        switch self {
        case .original: return nil
        case .portrait: return 4.0/5
        case .square: return 1
        case .story: return 9.0/16
        }
    }
}

struct CropSettings: Codable, Equatable, Sendable {
    var ratio: SocialRatio = .original
    // Centro normalizado en coordenadas de Core Image, desde abajo.
    var x: Double = 0.5
    var y: Double = 0.5

    func rect(in extent: CGRect) -> CGRect {
        guard let aspect = ratio.aspect, extent.width > 0, extent.height > 0 else { return extent }
        let units: (CGFloat, CGFloat)
        switch ratio {
        case .portrait: units = (4, 5)
        case .square: units = (1, 1)
        case .story: units = (9, 16)
        case .original: return extent
        }
        let unit = floor(min(extent.width / units.0, extent.height / units.1))
        let width = unit >= 1 ? unit * units.0 : min(extent.width, extent.height * aspect)
        let height = unit >= 1 ? unit * units.1 : min(extent.height, extent.width / aspect)
        let cx = min(extent.maxX-width/2, max(extent.minX+width/2, extent.minX+CGFloat(x)*extent.width))
        let cy = min(extent.maxY-height/2, max(extent.minY+height/2, extent.minY+CGFloat(y)*extent.height))
        return CGRect(x: max(extent.minX, min(extent.maxX-width, (cx-width/2).rounded())),
                      y: max(extent.minY, min(extent.maxY-height, (cy-height/2).rounded())),
                      width: width, height: height)
    }

    func apply(to image: CIImage) -> CIImage {
        let r = rect(in: image.extent)
        guard ratio != .original else { return image }
        return image.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
    }
}
