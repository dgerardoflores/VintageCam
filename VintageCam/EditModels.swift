import Foundation

struct EditSettings: Codable, Equatable, Sendable {
    var exposure = 0.0
    var brightness = 0.0
    var contrast = 1.0
    var saturation = 1.0
    var warmth = 0.0
    var shadows = 0.0
    var highlights = 0.0
    var grain = 1.0
    var vignette = 0.0
    var bloom = 0.0
    var halation = 0.0

    var hasImageEffects: Bool {
        var copy = self
        copy.grain = 1
        return copy != Self()
    }
}

struct EditRecipe: Codable, Equatable, Sendable {
    var style: PhotoStyle = .originalVintage
    var intensity = 1.0
    var settings = EditSettings()
}

struct SavedLook: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var recipe: EditRecipe
}
