import CoreImage
import CoreVideo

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
