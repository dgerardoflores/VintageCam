import SwiftUI
import PhotosUI
import Photos
import UIKit

struct EditorView: View {
    @AppStorage("favoriteStyles") private var favoriteStorage = "originalVintage"
    @AppStorage("savedLooks") private var lookStorage = "[]"
    @AppStorage("exportFormat") private var exportFormat = ExportFormat.heif.rawValue
    @AppStorage("preserveHDR") private var preserveHDR = true
    @AppStorage("preserveMetadata") private var preserveMetadata = true
    @AppStorage("preserveLocation") private var preserveLocation = false
    @State private var info: PhotoInfo?
    @State private var interacting = false
    @State private var selection: PhotosPickerItem?
    @State private var original: Data?
    @State private var originalPreview: UIImage?
    @State private var preview: UIImage?
    @State private var thumbnails: [PhotoStyle: UIImage] = [:]
    @State private var recipe = EditRecipe()
    @State private var favoritesOnly = false
    @State private var comparing = false
    @State private var split = 0.5
    @State private var loading = false
    @State private var rendering = false
    @State private var saving = false
    @State private var revision = UUID()
    @State private var photoID = UUID()
    @State private var previewTask: Task<Void, Never>?
    @State private var showSaveLook = false
    @State private var showLooks = false
    @State private var lookName = ""
    @State private var message: String?
    @State private var showMessage = false

    private var favorites: Set<PhotoStyle> {
        Set(favoriteStorage.split(separator: ",").compactMap { PhotoStyle(rawValue: String($0)) })
    }
    private var looks: [SavedLook] {
        (try? JSONDecoder().decode([SavedLook].self, from: Data(lookStorage.utf8))) ?? []
    }
    private var visibleStyles: [PhotoStyle] {
        let ordered = [PhotoStyle.originalVintage, .unfiltered] + PhotoStyle.allCases.filter {
            $0 != .originalVintage && $0 != .unfiltered
        }
        return ordered.filter { !favoritesOnly || favorites.contains($0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    photoView
                    PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                        Label("Seleccionar foto", systemImage: "photo")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(loading || saving)
                    if original != nil {
                        stylePicker
                        HStack {
                            Text("Intensidad").font(.headline)
                            Spacer()
                            Text("\(Int(recipe.intensity * 100)) %").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: $recipe.intensity, in: 0...1, step: 0.01) { editing in
                            interacting = editing
                            if !editing { schedulePreview() }
                        }
                            .accessibilityLabel("Intensidad del filtro")
                        adjustments
                        exportSettings
                        HStack {
                            Button {
                                lookName = ""
                                showSaveLook = true
                            } label: {
                                Label("Guardar estilo", systemImage: "bookmark")
                            }
                            Spacer()
                            Button {
                                showLooks = true
                            } label: {
                                Label("Mis estilos", systemImage: "books.vertical")
                            }
                        }
                        .buttonStyle(.bordered)
                        Button {
                            savePhoto()
                        } label: {
                            Label("Guardar copia en Fotos", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
                .disabled(saving)
            }
            .navigationTitle("Vintage Cam")
            .onChange(of: selection) { _, item in
                if let item { load(item) }
            }
            .onChange(of: recipe) { _, _ in schedulePreview() }
            .alert("Guardar estilo", isPresented: $showSaveLook) {
                TextField("Nombre del estilo", text: $lookName)
                Button("Guardar") { saveLook() }
                    .disabled(lookName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancelar", role: .cancel) {}
            }
            .alert("Vintage Cam", isPresented: $showMessage) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
            .sheet(isPresented: $showLooks) {
                NavigationStack {
                    List {
                        if looks.isEmpty {
                            Text("Guarda un estilo para reutilizarlo en otras fotos.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(looks) { look in
                            Button {
                                recipe = look.recipe
                                comparing = false
                                showLooks = false
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(look.name).foregroundStyle(.primary)
                                    Text(look.recipe.style.name).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            var updated = looks
                            updated.remove(atOffsets: offsets)
                            storeLooks(updated)
                        }
                    }
                    .navigationTitle("Mis estilos")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Listo") { showLooks = false }
                        }
                    }
                }
            }
        }
    }

    private var photoView: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                ZStack {
                    RoundedRectangle(cornerRadius: 20).fill(Color.secondary.opacity(0.10))
                    if let preview, let originalPreview {
                        Image(uiImage: comparing ? originalPreview : preview)
                            .resizable().scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                        if comparing {
                            Image(uiImage: preview).resizable().scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .mask(alignment: .leading) {
                                    Rectangle().frame(width: geo.size.width * split)
                                }
                            let x = geo.size.width * split
                            Rectangle().fill(.white).frame(width: 2)
                                .position(x: x, y: geo.size.height / 2)
                            Image(systemName: "arrow.left.and.right")
                                .font(.caption.bold()).foregroundStyle(.black)
                                .padding(9).background(.white, in: Circle())
                                .position(x: x, y: geo.size.height / 2)
                            Color.clear.contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                    split = min(1, max(0, value.location.x / max(1, geo.size.width)))
                                })
                        }
                    } else if loading {
                        ProgressView("Abriendo foto…")
                    } else {
                        ContentUnavailableView("Tu foto vintage", systemImage: "photo.on.rectangle",
                            description: Text("Selecciona una imagen de tu fototeca."))
                    }
                    if rendering && !comparing {
                        ProgressView().padding(8).background(.regularMaterial, in: Circle())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .padding(10)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
            }
            .frame(height: 320)
            if original != nil {
                Button {
                    comparing.toggle()
                } label: {
                    Label(comparing ? "Cerrar comparación" : "Comparar antes y después",
                          systemImage: "rectangle.split.2x1")
                }
                .font(.subheadline)
                if comparing {
                    Text("Arrastra la línea para comparar.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var stylePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Filtros").font(.headline)
            Picker("Colección", selection: $favoritesOnly) {
                Text("Todos").tag(false)
                Text("Favoritos").tag(true)
            }
            .pickerStyle(.segmented)
            if visibleStyles.isEmpty {
                Text("Toca el corazón de un filtro para añadirlo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(visibleStyles) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            ZStack(alignment: .topTrailing) {
                                Button {
                                    recipe.style = item
                                    comparing = false
                                } label: {
                                    ZStack {
                                        Color(red: Double((item.swatch >> 16) & 255) / 255,
                                              green: Double((item.swatch >> 8) & 255) / 255,
                                              blue: Double(item.swatch & 255) / 255)
                                        if let thumb = thumbnails[item] {
                                            Image(uiImage: thumb).resizable().scaledToFill()
                                        }
                                    }
                                    .frame(width: 90, height: 78)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(recipe.style == item ? Color.accentColor : .clear, lineWidth: 3)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(item.name)
                                .accessibilityAddTraits(recipe.style == item ? .isSelected : [])
                                Button { toggleFavorite(item) } label: {
                                    Image(systemName: favorites.contains(item) ? "heart.fill" : "heart")
                                        .font(.caption.bold())
                                        .foregroundStyle(favorites.contains(item) ? .pink : .white)
                                        .padding(6)
                                        .background(.black.opacity(0.55), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(favorites.contains(item) ? "Quitar de favoritos" : "Añadir a favoritos")
                                .padding(4)
                            }
                            Text(item.name).font(.caption.weight(recipe.style == item ? .bold : .regular))
                                .lineLimit(2).frame(width: 90, alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 3)
            }
            Text(recipe.style.description).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var exportSettings: some View {
        DisclosureGroup("Calidad y exportación") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Formato", selection: $exportFormat) {
                    ForEach(ExportFormat.allCases) { format in Text(format.title).tag(format.rawValue) }
                }.pickerStyle(.segmented)
                Toggle("Conservar HDR si está disponible", isOn: $preserveHDR)
                    .disabled(exportFormat == ExportFormat.jpeg.rawValue)
                Toggle("Conservar datos de cámara y fecha", isOn: $preserveMetadata)
                Toggle("Conservar ubicación GPS", isOn: $preserveLocation)
                    .disabled(!preserveMetadata)
                Text(exportFormat == ExportFormat.jpeg.rawValue
                     ? "JPEG exporta en SDR. HEIF permite HDR en fotos compatibles."
                     : "HEIF conserva HDR cuando la foto lo contiene. La copia mantiene las dimensiones originales.")
                    .font(.caption).foregroundStyle(.secondary)
                if let info {
                    Text("\(info.width) × \(info.height) píxeles · \(info.hdr ? "HDR" : "SDR")")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }.padding(.top, 10)
        }
        .padding()
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }

    private var adjustments: some View {
        VStack(spacing: 14) {
            DisclosureGroup("Luz y color") {
                VStack(spacing: 12) {
                    control("Exposición", \.exposure, -2...2)
                    control("Brillo", \.brightness, -0.3...0.3)
                    control("Contraste", \.contrast, 0.5...1.5)
                    control("Saturación", \.saturation, 0...2)
                    control("Calidez", \.warmth, -1...1)
                    control("Sombras", \.shadows, -1...1)
                    control("Luces", \.highlights, -1...1)
                }.padding(.top, 10)
            }
            DisclosureGroup("Textura y película") {
                VStack(spacing: 12) {
                    control("Grano", \.grain, 0...2)
                    control("Viñeta", \.vignette, 0...1)
                    control("Bloom", \.bloom, 0...1)
                    control("Halation", \.halation, 0...1)
                }.padding(.top, 10)
            }
            Button("Restablecer ajustes") { recipe.settings = EditSettings() }
                .font(.caption)
        }
        .padding()
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }

    private func control(_ title: String, _ key: WritableKeyPath<EditSettings, Double>,
                         _ range: ClosedRange<Double>) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(recipe.settings[keyPath: key], format: .number.precision(.fractionLength(2)))
                    .monospacedDigit().foregroundStyle(.secondary)
            }.font(.subheadline)
            Slider(value: Binding(get: { recipe.settings[keyPath: key] },
                                  set: { recipe.settings[keyPath: key] = $0 }), in: range) { editing in
                interacting = editing
                if !editing { schedulePreview() }
            }
                .accessibilityLabel(title)
        }
    }

    @MainActor private func toggleFavorite(_ style: PhotoStyle) {
        var updated = favorites
        if updated.contains(style) { updated.remove(style) } else { updated.insert(style) }
        favoriteStorage = PhotoStyle.allCases.filter { updated.contains($0) }.map(\.rawValue).joined(separator: ",")
    }

    @MainActor private func storeLooks(_ items: [SavedLook]) {
        if let data = try? JSONEncoder().encode(items), let text = String(data: data, encoding: .utf8) {
            lookStorage = text
        }
    }

    @MainActor private func saveLook() {
        let name = lookName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        storeLooks(looks + [SavedLook(name: name, recipe: recipe)])
    }

    @MainActor private func notify(_ text: String) {
        message = text
        showMessage = true
    }

    @MainActor private func load(_ item: PhotosPickerItem) {
        loading = true
        previewTask?.cancel()
        revision = UUID()
        let id = UUID()
        photoID = id
        Task {
            defer { if photoID == id { loading = false } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw PhotoFilter.Failure.decode }
                let (base, details) = try await Task.detached(priority: .userInitiated) {
                    let base = try PhotoFilter.preview(data, recipe: EditRecipe(intensity: 0))
                    return (base, try PhotoFilter.info(data))
                }.value
                guard photoID == id else { return }
                original = data
                originalPreview = UIImage(cgImage: base)
                info = details
                preview = nil
                thumbnails = [:]
                comparing = false
                makeThumbnails(data, id: id)
                schedulePreview()
            } catch {
                guard photoID == id else { return }
                rendering = false
                notify(error.localizedDescription)
            }
        }
    }

    @MainActor private func makeThumbnails(_ data: Data, id: UUID) {
        Task {
            let results = await Task.detached(priority: .utility) {
                var result: [PhotoStyle: CGImage] = [:]
                for style in PhotoStyle.allCases {
                    let recipe = EditRecipe(style: style)
                    if let thumb = try? PhotoFilter.preview(data, recipe: recipe, maxPixelSize: 180) {
                        result[style] = thumb
                    }
                }
                return result
            }.value
            guard photoID == id else { return }
            thumbnails = results.mapValues { UIImage(cgImage: $0) }
        }
    }

    @MainActor private func schedulePreview() {
        guard let original else { return }
        previewTask?.cancel()
        let id = UUID()
        revision = id
        let edits = recipe
        let size = interacting ? 900 : 1600
        rendering = true
        previewTask = Task {
            do {
                try await Task.sleep(nanoseconds: 50_000_000)
                let image = try await Task.detached(priority: .userInitiated) {
                    try PhotoFilter.preview(original, recipe: edits, maxPixelSize: size)
                }.value
                guard !Task.isCancelled, revision == id else { return }
                preview = UIImage(cgImage: image)
                rendering = false
            } catch {
                guard !Task.isCancelled, revision == id else { return }
                rendering = false
                notify(error.localizedDescription)
            }
        }
    }

    @MainActor private func savePhoto() {
        guard let original else { return }
        let edits = recipe
        let options = ExportOptions(format: ExportFormat(rawValue: exportFormat) ?? .heif,
                                    preserveHDR: preserveHDR, preserveMetadata: preserveMetadata,
                                    preserveLocation: preserveMetadata && preserveLocation)
        saving = true
        Task {
            defer { saving = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                notify("Permite añadir fotos en Ajustes para guardar una copia.")
                return
            }
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    try PhotoFilter.export(original, recipe: edits, options: options)
                }.value
                defer { try? FileManager.default.removeItem(at: file.url) }
                try await PHPhotoLibrary.shared().performChanges {
                    let resource = PHAssetResourceCreationOptions()
                    resource.uniformTypeIdentifier = file.format.fileType.identifier
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: file.url, options: resource)
                }
                notify(file.hdr ? "Copia HDR guardada en Fotos." : "Copia guardada en Fotos.")
            } catch {
                notify(error.localizedDescription)
            }
        }
    }
}
