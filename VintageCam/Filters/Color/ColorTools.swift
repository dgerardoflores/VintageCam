import Foundation

struct HueBand: Codable, Equatable, Sendable {
    var hue = 0.0
    var saturation = 0.0
    var luminance = 0.0
}

struct ColorTools: Codable, Equatable, Sendable {
    var shadows = 0.0
    var midtones = 0.0
    var highlights = 0.0
    var bands: [String: HueBand] = [:]
    var reference: ReferenceColor?
    static let colors = ["Red", "Yellow", "Green", "Aqua", "Blue", "Magenta"]
}
