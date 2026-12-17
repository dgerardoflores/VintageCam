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
    var colorTools = ColorTools()
}

// Los estilos guardados antes de incorporar el recorte mantienen el encuadre original.
extension EditRecipe {
    private enum CodingKeys: String, CodingKey { case style, lightroom, intensity, settings, crop, colorTools }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        style = try values.decodeIfPresent(PhotoStyle.self, forKey: .style) ?? .originalVintage
        lightroom = try values.decodeIfPresent(LightroomPreset.self, forKey: .lightroom)
        intensity = try values.decodeIfPresent(Double.self, forKey: .intensity) ?? 1
        settings = try values.decodeIfPresent(EditSettings.self, forKey: .settings) ?? EditSettings()
        crop = try values.decodeIfPresent(CropSettings.self, forKey: .crop) ?? CropSettings()
        colorTools = try values.decodeIfPresent(ColorTools.self, forKey: .colorTools) ?? ColorTools()
    }
}

struct SavedLook: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var recipe: EditRecipe
}

// Keep a single recoverable editing session in private application storage.
actor LocalEditSession {
    static let shared = LocalEditSession()
    private struct Record: Codable {
        var id: UUID
        var recipe: EditRecipe
    }

    private var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VintageCamSession", isDirectory: true)
    }
    private var index: URL { directory.appendingPathComponent("current.json") }
    private func imageURL(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".image") }
    private func record() throws -> Record {
        try JSONDecoder().decode(Record.self, from: Data(contentsOf: index))
    }

    func available() -> Bool { (try? record()).map { FileManager.default.fileExists(atPath: imageURL($0.id).path) } ?? false }

    func begin(id: UUID, image: Data, recipe: EditRecipe) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let previous = try? record()
        try image.write(to: imageURL(id), options: .atomic)
        do {
            try JSONEncoder().encode(Record(id: id, recipe: recipe)).write(to: index, options: .atomic)
        } catch {
            try? fm.removeItem(at: imageURL(id))
            throw error
        }
        if let previous, previous.id != id { try? fm.removeItem(at: imageURL(previous.id)) }
    }

    func update(id: UUID, recipe: EditRecipe) throws {
        guard var current = try? record(), current.id == id else { return }
        current.recipe = recipe
        try JSONEncoder().encode(current).write(to: index, options: .atomic)
    }

    func restore() throws -> (Data, EditRecipe) {
        let current = try record()
        return (try Data(contentsOf: imageURL(current.id)), current.recipe)
    }

    func clear() throws {
        let fm = FileManager.default
        let current = try? record()
        if let current, fm.fileExists(atPath: imageURL(current.id).path) {
            try fm.removeItem(at: imageURL(current.id))
        }
        if fm.fileExists(atPath: index.path) { try fm.removeItem(at: index) }
    }
}
