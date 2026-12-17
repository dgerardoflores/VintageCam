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
    var lightroom: LightroomPreset? = nil
    var intensity = 1.0
    var settings = EditSettings()
    var crop = CropSettings()
}

// Los estilos guardados antes de incorporar el recorte mantienen el encuadre original.
extension EditRecipe {
    private enum CodingKeys: String, CodingKey { case style, lightroom, intensity, settings, crop }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        style = try values.decodeIfPresent(PhotoStyle.self, forKey: .style) ?? .originalVintage
        lightroom = try values.decodeIfPresent(LightroomPreset.self, forKey: .lightroom)
        intensity = try values.decodeIfPresent(Double.self, forKey: .intensity) ?? 1
        settings = try values.decodeIfPresent(EditSettings.self, forKey: .settings) ?? EditSettings()
        crop = try values.decodeIfPresent(CropSettings.self, forKey: .crop) ?? CropSettings()
    }
}

struct SavedLook: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var recipe: EditRecipe
}
