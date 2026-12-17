import SwiftUI
import PhotosUI
import Photos
import UIKit

struct EditorView: View {
    @AppStorage("adaptiveVintageEnabled") private var adaptiveEnabled = true
    @State private var adaptiveProfile: AdaptiveProfile?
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
    @State private var thumbnailRevision = UUID()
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

    private enum Panel: String, CaseIterable, Identifiable {
        case filters = "Filtros", adjustments = "Ajustes", export = "Salida"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .filters: return "camera.filters"
            case .adjustments: return "slider.horizontal.3"
            case .export: return "square.and.arrow.up"
            }
        }
    }

    @State private var panel: Panel = .filters
    private let accent = Color(red: 1, green: 0.72, blue: 0.40)
    private let canvas = Color(red: 0.065, green: 0.067, blue: 0.075)
    private let surface = Color(red: 0.115, green: 0.119, blue: 0.13)

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header
                if original == nil {
                    welcome
                } else {
                    photoView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                    editorPanel
                        .frame(height: min(360, max(210, geometry.size.height * 0.40)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(canvas.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(accent)
        .onChange(of: selection) { _, item in
            if let item { load(item) }
        }
        .onChange(of: recipe) { _, _ in schedulePreview() }
        .onChange(of: adaptiveEnabled) { _, _ in
            schedulePreview()
            if let original {
                makeThumbnails(original, id: photoID, profile: adaptiveEnabled ? (adaptiveProfile ?? .fixed) : .fixed)
            }
        }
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
                            VStack(alignment: .leading, spacing: 4) {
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
            .presentationDetents([.medium, .large])
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if original != nil {
                PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(surface, in: Circle())
                }
                .accessibilityLabel("Cambiar foto")
                .disabled(loading || saving)
            } else {
                Image(systemName: "camera.aperture")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(accent)
                    .frame(width: 42, height: 42)
                    .background(surface, in: RoundedRectangle(cornerRadius: 13))
            }
            Text("Vintage Cam")
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .lineLimit(1)
            Spacer(minLength: 4)
            if original != nil {
                Button {
                    savePhoto()
                } label: {
                    HStack(spacing: 6) {
                        if saving { ProgressView().tint(canvas) }
                        else { Image(systemName: "square.and.arrow.down") }
                        Text("Guardar")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(canvas)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(accent, in: Capsule())
                }
                .disabled(loading || saving || preview == nil)
                .accessibilityLabel("Guardar copia en Fotos")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 12)
            ZStack {
                RoundedRectangle(cornerRadius: 38)
                    .fill(LinearGradient(colors: [Color(red: 0.33, green: 0.21, blue: 0.15), surface],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 164, height: 164)
                Image(systemName: "photo.stack")
                    .font(.system(size: 68, weight: .ultraLight))
                    .foregroundStyle(accent)
            }
            .accessibilityHidden(true)
            Text("Tu estudio vintage")
                .font(.system(size: 30, weight: .semibold, design: .rounded))
            Text("Elige una foto y encuentra tu estilo con filtros de película y controles de color.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 310)
            PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                HStack {
                    if loading { ProgressView().tint(canvas) }
                    else { Image(systemName: "photo") }
                    Text(loading ? "Abriendo…" : "Elegir foto")
                }
                .font(.headline)
                .foregroundStyle(canvas)
                .padding(.horizontal, 32)
                .frame(minHeight: 52)
                .background(accent, in: Capsule())
            }
            .disabled(loading)
            Spacer(minLength: 12)
            Label("Edición local · calidad original", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 16)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var photoView: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 22).fill(surface)
                if let base = originalPreview {
                    Image(uiImage: comparing ? base : (preview ?? base))
                        .resizable().scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                    if comparing, let preview {
                        Image(uiImage: preview).resizable().scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: geo.size.width * split)
                            }
                        Rectangle().fill(.white).frame(width: 2)
                            .position(x: geo.size.width * split, y: geo.size.height / 2)
                        Image(systemName: "arrow.left.and.right")
                            .font(.caption.bold()).foregroundStyle(.black)
                            .padding(9).background(.white, in: Circle())
                            .position(x: geo.size.width * split, y: geo.size.height / 2)
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                split = min(1, max(0, value.location.x / max(1, geo.size.width)))
                            })
                    }
                }
                VStack {
                    HStack {
                        if comparing {
                            Text("Arrastra para comparar")
                                .font(.caption.weight(.medium))
                                .padding(8).background(.ultraThinMaterial, in: Capsule())
                        }
                        Spacer()
                        Button {
                            comparing.toggle()
                            split = 0.5
                        } label: {
                            Image(systemName: comparing ? "xmark" : "rectangle.split.2x1")
                                .font(.system(size: 17, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .accessibilityLabel(comparing ? "Cerrar comparación" : "Comparar con original")
                    }
                    Spacer()
                }
                .padding(10)
                if rendering && !comparing {
                    ProgressView().padding(8).background(.regularMaterial, in: Circle())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22))
        }
    }

    private var editorPanel: some View {
        VStack(spacing: 0) {
            Capsule().fill(.secondary.opacity(0.45))
                .frame(width: 34, height: 4).padding(.top, 8).padding(.bottom, 5)
            HStack(spacing: 4) {
                ForEach(Panel.allCases) { item in
                    Button {
                        panel = item
                        comparing = false
                    } label: {
                        Label(item.rawValue, systemImage: item.icon)
                            .font(.subheadline.weight(panel == item ? .semibold : .medium))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 42)
                            .foregroundStyle(panel == item ? canvas : .secondary)
                            .background(panel == item ? accent : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(panel == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            ScrollView {
                Group {
                    switch panel {
                    case .filters: stylePicker
                    case .adjustments: adjustments
                    case .export: exportSettings
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
        }
        .background(surface, in: UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24))
    }

    private var stylePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(recipe.style.name).font(.headline)
                Spacer()
                Button {
                    toggleFavorite(recipe.style)
                } label: {
                    Image(systemName: favorites.contains(recipe.style) ? "heart.fill" : "heart")
                        .foregroundStyle(favorites.contains(recipe.style) ? accent : .secondary)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel(favorites.contains(recipe.style) ? "Quitar de favoritos" : "Añadir a favoritos")
                Menu {
                    Button {
                        lookName = ""
                        showSaveLook = true
                    } label: { Label("Guardar estilo actual", systemImage: "bookmark") }
                    Button { showLooks = true } label: { Label("Mis estilos", systemImage: "books.vertical") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3).frame(width: 40, height: 40)
                }
                .accessibilityLabel("Opciones de estilos")
            }
            HStack(spacing: 8) {
                filterChip("Todos", selected: !favoritesOnly) { favoritesOnly = false }
                filterChip("Favoritos", selected: favoritesOnly) { favoritesOnly = true }
            }
            if visibleStyles.isEmpty {
                Text("Añade filtros a favoritos con el corazón.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(visibleStyles) { item in
                        Button {
                            recipe.style = item
                            comparing = false
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                ZStack(alignment: .bottomTrailing) {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(Color(red: Double((item.swatch >> 16) & 255) / 255,
                                                    green: Double((item.swatch >> 8) & 255) / 255,
                                                    blue: Double(item.swatch & 255) / 255))
                                    if let thumb = thumbnails[item] {
                                        Image(uiImage: thumb).resizable().scaledToFill()
                                    }
                                    if recipe.style == item {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(accent, canvas).padding(4)
                                    }
                                }
                                .frame(width: 96, height: 70)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(recipe.style == item ? accent : .clear, lineWidth: 2)
                                }
                                Text(item.name).font(.caption.weight(recipe.style == item ? .semibold : .regular))
                                    .lineLimit(1).frame(width: 96, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(recipe.style == item ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            HStack {
                Text("Intensidad").font(.subheadline.weight(.medium))
                Spacer()
                Text("\(Int(recipe.intensity * 100)) %")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: $recipe.intensity, in: 0...1, step: 0.01) { editing in
                interacting = editing
                if !editing { schedulePreview() }
            }
            .accessibilityLabel("Intensidad del filtro")
            if recipe.style == .originalVintage {
                Toggle("Adaptar a la foto", isOn: $adaptiveEnabled)
                    .font(.subheadline.weight(.medium))
                if adaptiveEnabled, let adaptiveProfile {
                    Text("Perfil automático · \(adaptiveProfile.scene.rawValue)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(recipe.style.description).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func filterChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.semibold))
                .foregroundStyle(selected ? accent : .secondary)
                .padding(.horizontal, 12).frame(minHeight: 34)
                .background(selected ? accent.opacity(0.15) : .white.opacity(0.05), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var exportSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Calidad y exportación").font(.headline)
            Picker("Formato", selection: $exportFormat) {
                ForEach(ExportFormat.allCases) { format in Text(format.title).tag(format.rawValue) }
            }.pickerStyle(.segmented)
            Toggle("Conservar HDR si está disponible", isOn: $preserveHDR)
                .disabled(exportFormat == ExportFormat.jpeg.rawValue)
            Toggle("Conservar datos de cámara y fecha", isOn: $preserveMetadata)
            Toggle("Conservar ubicación GPS", isOn: $preserveLocation)
                .disabled(!preserveMetadata)
            if let info {
                Text("\(info.width) × \(info.height) píxeles · \(info.hdr ? "HDR" : "SDR")")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(exportFormat == ExportFormat.jpeg.rawValue
                 ? "JPEG se guarda en SDR."
                 : "HEIF conserva HDR cuando es compatible.")
                .font(.caption).foregroundStyle(.secondary)
        }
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
        .font(.subheadline.weight(.medium))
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
                let (base, details, profile) = try await Task.detached(priority: .userInitiated) {
                    let base = try PhotoFilter.preview(data, recipe: EditRecipe(intensity: 0))
                    return (base, try PhotoFilter.info(data), try PhotoFilter.analyze(data))
                }.value
                guard photoID == id else { return }
                original = data
                originalPreview = UIImage(cgImage: base)
                info = details
                adaptiveProfile = profile
                preview = nil
                thumbnails = [:]
                comparing = false
                makeThumbnails(data, id: id, profile: adaptiveEnabled ? profile : .fixed)
                schedulePreview()
            } catch {
                guard photoID == id else { return }
                rendering = false
                notify(error.localizedDescription)
            }
        }
    }

    @MainActor private func makeThumbnails(_ data: Data, id: UUID, profile: AdaptiveProfile) {
        let token = UUID()
        thumbnailRevision = token
        Task {
            let results = await Task.detached(priority: .utility) {
                var result: [PhotoStyle: CGImage] = [:]
                for style in PhotoStyle.allCases {
                    let recipe = EditRecipe(style: style)
                    if let thumb = try? PhotoFilter.preview(data, recipe: recipe, maxPixelSize: 180, profile: profile) {
                        result[style] = thumb
                    }
                }
                return result
            }.value
            guard photoID == id, thumbnailRevision == token else { return }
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
        let profile: AdaptiveProfile = adaptiveEnabled ? (adaptiveProfile ?? .fixed) : .fixed
        rendering = true
        previewTask = Task {
            do {
                try await Task.sleep(nanoseconds: 50_000_000)
                let image = try await Task.detached(priority: .userInitiated) {
                    try PhotoFilter.preview(original, recipe: edits, maxPixelSize: size, profile: profile)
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
        let profile: AdaptiveProfile = adaptiveEnabled ? (adaptiveProfile ?? .fixed) : .fixed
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
                    try PhotoFilter.export(original, recipe: edits, options: options, profile: profile)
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
