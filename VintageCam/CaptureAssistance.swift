import CoreImage
import CoreGraphics
import Vision

enum CaptureAssistRules {
    static func isDark(face: Double, scene: Double) -> Bool {
        face < 0.23 || (face < 0.36 && scene - face > 0.16)
    }

    static func eyesMayBeClosed(left: Double, right: Double) -> Bool {
        left < 0.15 && right < 0.15
    }
}

enum EyeAssessment: Sendable {
    case open, likelyClosed, unknown
}

struct AssistedCandidate: @unchecked Sendable {
    let data: Data
    let thumbnail: CGImage?
    let sharpness: SharpnessReport
    let eyes: EyeAssessment

    var rank: Double {
        let eyePenalty = eyes == .likelyClosed ? 2.0 : 0
        let blurPenalty = sharpness.verdict == .likelyBlurred ? 1.0 : 0
        return min(1, sharpness.ratio) + min(0.2, sharpness.texture)
            + (eyes == .open ? 0.15 : 0) - eyePenalty - blurPenalty
    }
}

enum CaptureAssistance {
    static func evaluate(_ data: Data, checkEyes: Bool) -> AssistedCandidate {
        let (sharpness, image) = CaptureSharpness.review(data)
        var eyes = EyeAssessment.unknown
        if checkEyes, let image {
            let request = VNDetectFaceLandmarksRequest()
            if (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil {
                let faces = (request.results ?? []).filter {
                    $0.confidence > 0.7 && $0.boundingBox.width * CGFloat(image.width) > 55
                        && abs($0.yaw?.doubleValue ?? 0) < 0.5
                }
                var foundOpen = false, foundClosed = false
                for face in faces {
                    guard let left = face.landmarks?.leftEye, let right = face.landmarks?.rightEye else { continue }
                    func aspect(_ eye: VNFaceLandmarkRegion2D) -> Double? {
                        let points = eye.normalizedPoints
                        guard points.count >= 4 else { return nil }
                        let xs = points.map { Double($0.x) * Double(face.boundingBox.width) * Double(image.width) }
                        let ys = points.map { Double($0.y) * Double(face.boundingBox.height) * Double(image.height) }
                        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(), x1 > x0 else { return nil }
                        return (y1 - y0) / (x1 - x0)
                    }
                    guard let l = aspect(left), let r = aspect(right) else { continue }
                    if CaptureAssistRules.eyesMayBeClosed(left: l, right: r) { foundClosed = true }
                    else { foundOpen = true }
                }
                if foundClosed { eyes = .likelyClosed }
                else if foundOpen { eyes = .open }
            }
        }
        return AssistedCandidate(data: data, thumbnail: image, sharpness: sharpness, eyes: eyes)
    }
}

// Analyze at most one small frame at a time, away from the capture queue.
final class FaceLightAnalyzer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.vintagecam.face-light", qos: .utility)
    private let slot = DispatchSemaphore(value: 1)
    private var darkFrames = 0
    private var clearFrames = 0
    private var warning = false
    private let context = CIContext(options: [.cacheIntermediates: false])

    func submit(_ image: CIImage, completion: @escaping @Sendable (Bool) -> Void) {
        guard slot.wait(timeout: .now()) == .success else { return }
        queue.async {
            defer { self.slot.signal() }
            let request = VNDetectFaceRectanglesRequest()
            do {
                try VNImageRequestHandler(ciImage: image, orientation: .up).perform([request])
                func luma(_ rect: CGRect) -> Double? {
                    guard rect.width > 1, rect.height > 1 else { return nil }
                    let average = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
                    var pixel = [UInt8](repeating: 0, count: 4)
                    self.context.render(average, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                        format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                    return (0.2126 * Double(pixel[0]) + 0.7152 * Double(pixel[1]) + 0.0722 * Double(pixel[2])) / 255
                }
                let extent = image.extent
                let background = luma(extent) ?? 0.5
                let faces = (request.results ?? []).filter { $0.confidence > 0.65 && $0.boundingBox.width > 0.06 }
                let dark = faces.contains { face in
                    let b = face.boundingBox
                    let rect = CGRect(x: extent.minX + b.minX * extent.width, y: extent.minY + b.minY * extent.height,
                                      width: b.width * extent.width, height: b.height * extent.height).intersection(extent)
                    guard let faceLight = luma(rect) else { return false }
                    return CaptureAssistRules.isDark(face: faceLight, scene: background)
                }
                if dark { self.darkFrames += 1; self.clearFrames = 0 }
                else { self.clearFrames += 1; self.darkFrames = 0 }
                if self.darkFrames >= 2 { self.warning = true }
                if self.clearFrames >= 2 { self.warning = false }
                completion(self.warning)
            } catch { completion(false) }
        }
    }
}
