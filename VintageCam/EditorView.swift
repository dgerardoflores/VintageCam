import SwiftUI
import PhotosUI
import Photos
import UIKit
import UniformTypeIdentifiers

struct EditorView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("adaptiveVintageEnabled") private var adaptiveEnabled = true
    @State private var adaptiveProfile: AdaptiveProfile?
    @AppStorage("favoriteStyles") private var favoriteStorage = "originalVintage"
    @AppStorage("lightroomPresets") private var presetStorage = "[]"
    @State private var importingPresets = false
    @State private var showPresets = false
    @AppStorage("savedLooks") private var lookStorage = "[]"
    @AppStorage("exportFormat") private var exportFormat = ExportFormat.heif.rawValue
    @AppStorage("preserveHDR") private var preserveHDR = true
    @AppStorage("preserveMetadata") private var preserveMetadata = true
    @AppStorage("preserveLocation") private var preserveLocation = false
    @State private var info: PhotoInfo?
    @State private var interacting = false
    @State private var selection: PhotosPickerItem?
    @State private var referenceSelection: PhotosPickerItem?
    @State private var original: Data?
    @State private var originalPreview: UIImage?
    @State private var preview: UIImage?
    @State private var thumbnails: [PhotoStyle: UIImage] = [:]
    @State private var reviewed: QualityReview.Preview?
    @State private var reviewedRequest: EditRecipe?
    @State private var reviewedAdaptive = false
    @StateObject private var editor = PhotoEditorViewModel()
    private var recipe: EditRecipe {
        get { editor.recipe }
        nonmutating set { editor.recipe = newValue }
    }
    @State private var sessionID: UUID?
    @State private var sessionAvailable = false
    @State private var sessionWrite: Task<Void, Never>?
    @State private var favoritesOnly = false
    @State private var comparing = false
    @State private var split = 0.5
    @State private var loading = false
    @State private var rendering = false
    @State private var saving = false
    @State private var showCamera = false
    @State private var showVideoLibrary = false
    @State private var showPhotoProjects = false
    @State private var showObjectRemoval = false
    @State private var beforeObjectRemoval: Data?
    @State private var sharing = false
    @State private var shareItem: SharedPhoto?
    @State private var shareURL: URL?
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
    private var presets: [LightroomPreset] {
        (try? JSONDecoder().decode([LightroomPreset].self, from: Data(presetStorage.utf8))) ?? []
    }
    private func storePresets(_ items: [LightroomPreset]) {
        if let data = try? JSONEncoder().encode(items) { presetStorage = String(decoding: data, as: UTF8.self) }
    }
    private func importPresets(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError { notify(error.localizedDescription) }
        case .success(let urls):
            var updated = presets
            var errors: [String] = []
            var added = 0
            for url in urls {
                do {
                    let preset = try LightroomPreset.read(url)
                    updated.append(preset)
                    added += 1
                } catch { errors.append("\(url.lastPathComponent) · \(error.localizedDescription)") }
            }
            storePresets(updated)
            if !errors.isEmpty {
                notify("Importados \(added). " + errors.joined(separator: " · "))
            } else if added > 0 {
                notify("Se importaron \(added) presets. Disponibles en Mis presets Lightroom.")
            }
        }
    }
    private var looks: [SavedLook] {
        (try? JSONDecoder().decode([SavedLook].self, from: Data(lookStorage.utf8))) ?? []
    }
    private var visibleStyles: [PhotoStyle] {
        let ordered = [PhotoStyle.originalVintage, .polaroid600, .unfiltered] + PhotoStyle.allCases.filter {
            $0 != .originalVintage && $0 != .polaroid600 && $0 != .unfiltered
        }
        return ordered.filter { !favoritesOnly || favorites.contains($0) }
    }

    private enum Panel: String, CaseIterable, Identifiable {
        case filters = "Filtros", adjustments = "Ajustes", crop = "Formato", export = "Salida"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .filters: return "camera.filters"
            case .adjustments: return "slider.horizontal.3"
            case .crop: return "crop"
            case .export: return "square.and.arrow.up"
            }
        }
    }

    @State private var panel: Panel = .filters
    private let accent = Color.white
    private let canvas = Color(red: 0.045, green: 0.045, blue: 0.05)
    private let surface = Color(red: 0.105, green: 0.105, blue: 0.115)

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
        .onChange(of: referenceSelection) { _, item in
            guard let item, let original else { return }
            let id = photoID
            Task { @MainActor in
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw PhotoFilter.Failure.decode }
                    let match = try await Task.detached { try ReferenceColor.estimate(source: original, reference: data) }.value
                    guard photoID == id else { return }
                    recipe.colorTools.reference = match
                } catch { notify(error.localizedDescription) }
                referenceSelection = nil
            }
        }
        .onChange(of: selection) { _, item in
            if let item { load(item) }
        }
        .task { sessionAvailable = await LocalEditSession.shared.available() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, let id = sessionID {
                sessionWrite?.cancel()
                let current = recipe
                Task { try? await LocalEditSession.shared.update(id: id, recipe: current) }
            }
        }
        .onChange(of: recipe) { _, next in
            editor.recordHistory(next, interacting: interacting)
            persistRecipe(next)
            schedulePreview()
        }
        .onChange(of: adaptiveEnabled) { _, _ in
            thumbnails = [:]
            schedulePreview()
        }
        .alert("Guardar estilo", isPresented: $showSaveLook) {
            TextField("Nombre del estilo", text: $lookName)
            Button("Guardar") { saveLook() }
                .disabled(lookName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancelar", role: .cancel) {}
        }
        .fileImporter(isPresented: $importingPresets, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            importPresets(result)
        }
        .sheet(isPresented: $showObjectRemoval) {
            if let original, let originalPreview {
                ObjectRemovalView(data: original, image: originalPreview) { output in
                    beforeObjectRemoval = original
                    loadCapture(output, recipe: recipe)
                }
            }
        }
        .sheet(isPresented: $showPresets) {
            NavigationStack {
                List {
                    if presets.isEmpty {
                        Text("Importa un archivo XMP o una foto DNG con ajustes Lightroom desde el menú de filtros.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(presets) { preset in
                        Button {
                            recipe.style = .unfiltered
                            recipe.lightroom = preset
                            comparing = false
                            showPresets = false
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(preset.name).foregroundStyle(.primary)
                                if !preset.unsupported.isEmpty {
                                    Text("Algunos ajustes no son compatibles")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        var items = presets
                        items.remove(atOffsets: offsets)
                        storePresets(items)
                    }
                }
                .navigationTitle("Presets Lightroom")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Listo") { showPresets = false }
                    }
                }
            }
        }
        .alert("Vintage Cam", isPresented: $showMessage) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
        .sheet(isPresented: $showVideoLibrary) { VideoLibraryView() }
        .sheet(isPresented: $showPhotoProjects) {
            PhotoLibraryProjectsView { data, saved in loadCapture(data, recipe: saved) }
        }
        .fullScreenCover(isPresented: $showCamera) {
            LiveCameraView(recipe: recipe, adaptive: adaptiveEnabled) { data, capturedRecipe in
                loadCapture(data, recipe: capturedRecipe)
            }
        }
        .sheet(item: $shareItem, onDismiss: {
            if let shareURL { try? FileManager.default.removeItem(at: shareURL) }
            shareURL = nil
        }) { item in
            ActivitySheet(url: item.url)
        }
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
                                Text(look.recipe.lightroom?.name ?? look.recipe.style.name).font(.caption).foregroundStyle(.secondary)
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
                Menu {
                    Button {
                        guard let original else { return }
                        let snapshot = recipe
                        Task {
                            do {
                                try await PhotoProjectStore.shared.save(original, recipe: snapshot)
                                notify("Proyecto guardado en la biblioteca.")
                            } catch { notify(error.localizedDescription) }
                        }
                    } label: { Label("Guardar proyecto", systemImage: "folder.badge.plus") }
                    Button { showObjectRemoval = true } label: {
                        Label("Eliminar objetos con IA", systemImage: "wand.and.stars")
                    }
                    if beforeObjectRemoval != nil {
                        Button("Restaurar antes de borrar", systemImage: "arrow.uturn.backward") {
                            if let previous = beforeObjectRemoval {
                                beforeObjectRemoval = nil
                                loadCapture(previous, recipe: recipe)
                            }
                        }
                    }
                    PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                        Label("Elegir de Fotos", systemImage: "photo")
                    }
                    Button { showCamera = true } label: { Label("Abrir cámara", systemImage: "camera") }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(surface, in: Circle())
                }
                .accessibilityLabel("Cambiar foto o abrir cámara")
                .disabled(loading || saving || sharing)
            } else {
                Image(systemName: "camera.aperture")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(accent)
                    .frame(width: 42, height: 42)
                    .background(surface, in: RoundedRectangle(cornerRadius: 13))
            }
            Text("Vintage Cam")
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button { showPhotoProjects = true } label: {
                Image(systemName: "folder").frame(width: 44, height: 44)
                    .background(surface, in: Circle())
            }
            .accessibilityLabel("Biblioteca de proyectos")
            Button { showVideoLibrary = true } label: {
                Image(systemName: "film").frame(width: 44, height: 44)
                    .background(surface, in: Circle())
            }
            .accessibilityLabel("Biblioteca de videos")
            if original != nil {
                Button {
                    sharePhoto()
                } label: {
                    Group {
                        if sharing { ProgressView().tint(.white) }
                        else { Image(systemName: "square.and.arrow.up") }
                    }
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(surface, in: Circle())
                }
                .disabled(loading || saving || sharing || rendering || preview == nil || reviewedRequest != recipe || reviewedAdaptive != adaptiveEnabled)
                .accessibilityLabel("Compartir foto")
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
                .disabled(loading || saving || sharing || rendering || preview == nil || reviewedRequest != recipe || reviewedAdaptive != adaptiveEnabled)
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
                    .fill(LinearGradient(colors: [Color(white: 0.25), surface],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 164, height: 164)
                Image(systemName: "photo.stack")
                    .font(.system(size: 68, weight: .ultraLight))
                    .foregroundStyle(accent)
            }
            .accessibilityHidden(true)
            Text("Edita tus fotos")
                .font(.system(size: 30, weight: .semibold, design: .rounded))
            Text("Color de película, detalles naturales y fotos listas para compartir.")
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
            Button { showCamera = true } label: {
                Label("Abrir cámara", systemImage: "camera")
                    .font(.headline)
                    .frame(minHeight: 44)
            }
            .disabled(loading)
            if sessionAvailable {
                Button("Recuperar última sesión") { restoreSession() }
                    .disabled(loading)
                Button("Eliminar sesión guardada", role: .destructive) {
                    Task {
                        do {
                            try await LocalEditSession.shared.clear()
                            sessionAvailable = false
                        } catch {
                            notify("No se pudo eliminar la sesión guardada.")
                        }
                    }
                }.font(.caption)
            }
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
                        .disabled(preview == nil || rendering)
                    }
                    Spacer()
                }
                .padding(10)
                if !comparing && !rendering, let reviewed {
                    VStack {
                        Spacer()
                        HStack {
                            Image(systemName: reviewed.report.accepted ? "checkmark.shield" : "exclamationmark.shield")
                            Text(qualityLabel(reviewed))
                        }
                        .font(.caption.weight(.medium))
                        .padding(8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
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
            HStack {
                Button { editor.undoEdit() } label: {
                    Label("Deshacer", systemImage: "arrow.uturn.backward")
                }.disabled(!editor.canUndo)
                Spacer()
                Button { showObjectRemoval = true } label: {
                    Label("Borrar IA", systemImage: "wand.and.stars")
                }
                .disabled(loading || rendering || saving || sharing)
                Spacer()
                Button { editor.redoEdit() } label: {
                    Label("Rehacer", systemImage: "arrow.uturn.forward")
                }.disabled(!editor.canRedo)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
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
                            .foregroundStyle(panel == item ? .white : .secondary)
                            .background(panel == item ? .white.opacity(0.13) : .clear, in: Capsule())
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
                    case .crop: cropSettings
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

    private var recommendedStyles: [PhotoStyle] {
        switch adaptiveProfile?.scene {
        case .portrait: return [.originalVintage, .porcelain, .softPortrait]
        case .lowLight: return [.nightFlash, .originalVintage, .silverGrain]
        case .bright: return [.porcelain, .originalVintage, .golden35]
        case .greenery, .landscape: return [.golden35, .originalVintage, .silverGrain]
        case .food: return [.golden35, .porcelain, .originalVintage]
        default: return [.originalVintage, .golden35, .porcelain]
        }
    }

    private var stylePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(recipe.lightroom?.name ?? recipe.style.name).font(.headline)
                Spacer()
                if recipe.lightroom == nil {
                Button {
                    toggleFavorite(recipe.style)
                } label: {
                    Image(systemName: favorites.contains(recipe.style) ? "heart.fill" : "heart")
                        .foregroundStyle(favorites.contains(recipe.style) ? accent : .secondary)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel(favorites.contains(recipe.style) ? "Quitar de favoritos" : "Añadir a favoritos")
                }
                Menu {
                    Button { importingPresets = true } label: { Label("Importar XMP o DNG", systemImage: "square.and.arrow.down") }
                    Button { showPresets = true } label: { Label("Presets Lightroom", systemImage: "slider.horizontal.3") }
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
            if adaptiveEnabled, let profile = adaptiveProfile {
                Text("Recomendados · " + profile.scene.rawValue)
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(recommendedStyles) { style in
                            filterChip(style.name, selected: recipe.lightroom == nil && recipe.style == style) {
                                recipe.lightroom = nil
                                recipe.style = style
                                comparing = false
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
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
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(visibleStyles) { item in
                        Button {
                            recipe.lightroom = nil
                            recipe.style = item
                            comparing = false
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                ZStack(alignment: .bottomTrailing) {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(LinearGradient(colors: palette(item), startPoint: .topLeading, endPoint: .bottomTrailing))
                                    if let thumbnail = thumbnails[item] {
                                        Image(uiImage: thumbnail).resizable().scaledToFill()
                                            .frame(width: 104, height: 64).clipped()
                                    }
                                    if recipe.lightroom == nil && recipe.style == item {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(accent, canvas).padding(4)
                                    }
                                }
                                .frame(width: 104, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(recipe.lightroom == nil && recipe.style == item ? accent : .clear, lineWidth: 2)
                                }
                                Text(item.name).font(.caption.weight(recipe.lightroom == nil && recipe.style == item ? .semibold : .regular))
                                    .lineLimit(1).frame(width: 104, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(recipe.lightroom == nil && recipe.lightroom == nil && recipe.style == item ? .isSelected : [])
                        .task(id: "\(photoID.uuidString)-\(adaptiveEnabled)-\(item.rawValue)") {
                            await loadThumbnail(item)
                        }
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
            Slider(value: $editor.recipe.intensity, in: 0...1, step: 0.01) { editing in
                interacting = editing
                if !editing { schedulePreview() }
            }
            .accessibilityLabel("Intensidad del filtro")
            if recipe.lightroom == nil && recipe.style.supportsAdaptive {
                Toggle("Adaptar a la foto", isOn: $adaptiveEnabled)
                    .font(.subheadline.weight(.medium))
                if adaptiveEnabled, let adaptiveProfile {
                    Text("Perfil automático · \(adaptiveProfile.scene.rawValue)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if recipe.style == .originalVintage && !MetalGrade.referenceAvailable {
                Text("La tabla Vintage original no está disponible. Se está usando Polaroid 600.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let preset = recipe.lightroom {
                Text(preset.unsupported.isEmpty ? "Preset Lightroom · conversión local aproximada" :
                    "Conversión parcial. Sin soporte para " + preset.unsupported.prefix(5).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(recipe.style.description).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func palette(_ style: PhotoStyle) -> [Color] {
        let colors: [UInt32]
        switch style {
        case .originalVintage: colors = [0x3C291F, 0xA66B47, 0xE2BD8D]
        case .polaroid600: colors = [0x514032, 0xC49769, 0xF2DCC0]
        case .softPortrait: colors = [0x6A4948, 0xC99082, 0xF1D5C3]
        case .goldenHour: colors = [0x754124, 0xD58B43, 0xF6D397]
        case .pastelGarden: colors = [0x526F61, 0xA6BBA0, 0xE6DEC8]
        case .cocoa: colors = [0x32241F, 0x79523D, 0xB89572]
        case .roseFilm: colors = [0x674450, 0xBD8294, 0xE8C3C0]
        case .cinemaTeal: colors = [0x17484C, 0x4C8E88, 0xDDA576]
        case .nightCity: colors = [0x222D4B, 0x53658F, 0xAC9AB5]
        case .compactFlash: colors = [0x524B42, 0xA99278, 0xE8DAC4]
        case .airyCream: colors = [0x9B8670, 0xD7C2A5, 0xF4E9D4]
        case .faded2000: colors = [0x5D5664, 0xA89795, 0xD8C8AE]
        case .silverMono: colors = [0x3E3E3E, 0x929292, 0xE0E0E0]
        case .noir: colors = [0x111111, 0x555555, 0xB4B4B4]
        case .golden35: colors = [0x493021, 0xBD7840, 0xF0D29B]
        case .porcelain: colors = [0x755A58, 0xD5B4A9, 0xF3E4D7]
        case .nightFlash: colors = [0x30252C, 0x735754, 0xD7A28A]
        case .instantSoft: colors = [0x796159, 0xD5B7A0, 0xF0DDC7]
        case .chrome80: colors = [0x243B53, 0x45899A, 0xE2AD64]
        case .muted400: colors = [0x504C41, 0x8F8978, 0xCBC2A7]
        case .tokyoNight: colors = [0x24243E, 0x605A91, 0xD18DAE]
        case .sundayFilm: colors = [0x594333, 0xC29263, 0xE8CD9D]
        case .silverGrain: colors = [0x242424, 0x888888, 0xD8D8D8]
        case .editorial160: colors = [0x665C57, 0xB3A295, 0xE5D9C6]
        case .unfiltered: colors = [0x555E68, 0x959DA4, 0xD2D6D9]
        }
        return colors.map { value in
            Color(red: Double((value >> 16) & 255)/255,
                  green: Double((value >> 8) & 255)/255, blue: Double(value & 255)/255)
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

    private var cropSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Formato para Instagram").font(.headline)
            Picker("Proporción", selection: Binding(get: { recipe.crop.ratio }, set: { ratio in
                recipe.crop = CropSettings(ratio: ratio)
            })) {
                ForEach(SocialRatio.allCases) { ratio in Text(ratio.title).tag(ratio) }
            }
            .pickerStyle(.segmented)
            if recipe.crop.ratio != .original {
                Text("Posición del recorte").font(.subheadline.weight(.medium))
                HStack {
                    Image(systemName: "arrow.left.and.right")
                    Slider(value: $editor.recipe.crop.x, in: 0...1)
                        .accessibilityLabel("Posición horizontal")
                }
                HStack {
                    Image(systemName: "arrow.up.and.down")
                    Slider(value: Binding(get: { 1 - recipe.crop.y }, set: { recipe.crop.y = 1 - $0 }), in: 0...1)
                        .accessibilityLabel("Posición vertical")
                }
                Button("Centrar recorte") { recipe.crop.x = 0.5; recipe.crop.y = 0.5 }
                    .font(.caption)
            }
            Text("Compartir prepara un JPEG de hasta 1080 × 1920 píxeles. Guardar conserva la resolución del recorte.")

                .font(.caption).foregroundStyle(.secondary)
        }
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
            ColorToolsView(tools: $editor.recipe.colorTools)
            PhotosPicker(selection: $referenceSelection, matching: .images) {
                Label("Igualar color con referencia", systemImage: "photo.on.rectangle")
            }
            if recipe.colorTools.reference != nil {
                Button("Quitar referencia") { recipe.colorTools.reference = nil }
            }
            Button("Restablecer ajustes") { recipe.settings = EditSettings(); recipe.colorTools = ColorTools() }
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

    @MainActor private func beginSession(id: UUID, data: Data, recipe: EditRecipe) async {
        sessionWrite?.cancel()
        do {
            try await LocalEditSession.shared.begin(id: id, image: data, recipe: recipe)
            guard photoID == id else { return }
            sessionID = id
            sessionAvailable = true
            if self.recipe != recipe { persistRecipe(self.recipe) }
        } catch {
            if photoID == id { sessionID = nil }
        }
    }

    @MainActor private func persistRecipe(_ value: EditRecipe) {
        guard let id = sessionID else { return }
        sessionWrite?.cancel()
        sessionWrite = Task {
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
                try Task.checkCancellation()
                try await LocalEditSession.shared.update(id: id, recipe: value)
            } catch { }
        }
    }

    @MainActor private func restoreSession() {
        loading = true
        Task {
            do {
                let (data, savedRecipe) = try await LocalEditSession.shared.restore()
                loading = false
                loadCapture(data, recipe: savedRecipe)
            } catch {
                loading = false
                notify("No se pudo recuperar la sesión.")
            }
        }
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
                sessionWrite?.cancel()
                sessionID = nil
                beforeObjectRemoval = nil
                editor.resetHistory(recipe)
                original = data
                originalPreview = UIImage(cgImage: base)
                info = details
                adaptiveProfile = profile
                preview = nil
                reviewed = nil
                reviewedRequest = nil
                thumbnails = [:]
                comparing = false
                schedulePreview()
                await beginSession(id: id, data: data, recipe: recipe)
            } catch {
                guard photoID == id else { return }
                rendering = false
                notify(error.localizedDescription)
            }
        }
    }

    @MainActor private func loadCapture(_ data: Data, recipe capturedRecipe: EditRecipe) {
        loading = true
        previewTask?.cancel()
        revision = UUID()
        let id = UUID()
        photoID = id
        Task {
            defer { if photoID == id { loading = false } }
            do {
                let (base, details, profile) = try await Task.detached(priority: .userInitiated) {
                    (try PhotoFilter.preview(data, recipe: EditRecipe(intensity: 0)),
                     try PhotoFilter.info(data), try PhotoFilter.analyze(data))
                }.value
                guard photoID == id else { return }
                original = data
                originalPreview = UIImage(cgImage: base)
                info = details
                adaptiveProfile = profile
                sessionWrite?.cancel()
                sessionID = nil
                editor.resetHistory(capturedRecipe)
                recipe = capturedRecipe
                preview = nil
                reviewed = nil
                reviewedRequest = nil
                thumbnails = [:]
                comparing = false
                panel = .filters
                schedulePreview()
                await beginSession(id: id, data: data, recipe: capturedRecipe)
            } catch {
                guard photoID == id else { return }
                rendering = false
                notify(error.localizedDescription)
            }
        }
    }

    @MainActor private func loadThumbnail(_ style: PhotoStyle) async {
        guard thumbnails[style] == nil, let original else { return }
        let id = photoID
        let adaptive = adaptiveEnabled
        let profile: AdaptiveProfile = adaptive ? (adaptiveProfile ?? .fixed) : .fixed
        do {
            let image = try await ReviewedThumbnailRenderer.shared.render(original, style: style, profile: profile)
            guard !Task.isCancelled, photoID == id, adaptiveEnabled == adaptive, let image else { return }
            thumbnails[style] = UIImage(cgImage: image)
        } catch {
            // El color de muestra permanece visible si la revisión falla.
        }
    }

    private func qualityLabel(_ result: QualityReview.Preview) -> String {
        if !result.report.accepted {
            return "Revisa los ajustes · " + result.report.reasons.joined(separator: " ")
        }
        if result.recipe != recipe {
            let percent = Int((result.recipe.intensity * 100).rounded())
            return "Calidad revisada · intensidad \(percent) %"
        }
        return result.report.visionUsed ? "Calidad revisada con Vision" : "Revisión técnica completada"
    }

    @MainActor private func schedulePreview() {
        guard let original else { return }
        previewTask?.cancel()
        let id = UUID()
        revision = id
        let edits = recipe
        let size = interacting ? 900 : 1600
        let adaptive = adaptiveEnabled
        let profile: AdaptiveProfile = adaptive ? (adaptiveProfile ?? .fixed) : .fixed
        reviewed = nil
        reviewedRequest = nil
        comparing = false
        rendering = true
        previewTask = Task {
            do {
                try await Task.sleep(nanoseconds: 250_000_000)
                let work = Task.detached(priority: .userInitiated) {
                    try QualityReview.render(original, recipe: edits, size: size, profile: profile)
                }
                let result = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                guard !Task.isCancelled, revision == id else { return }
                reviewed = result
                reviewedRequest = edits
                reviewedAdaptive = adaptive
                originalPreview = UIImage(cgImage: result.original)
                preview = result.image.map { UIImage(cgImage: $0) }
                rendering = false
            } catch {
                guard !Task.isCancelled, revision == id else { return }
                rendering = false
                notify(error.localizedDescription)
            }
        }
    }

    @MainActor private func sharePhoto() {
        guard let original, let reviewed, reviewed.report.accepted,
              reviewedRequest == recipe, reviewedAdaptive == adaptiveEnabled, !rendering else { return }
        let edits = reviewed.recipe
        let profile: AdaptiveProfile = adaptiveEnabled ? (adaptiveProfile ?? .fixed) : .fixed
        sharing = true
        Task {
            defer { sharing = false }
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    try PhotoFilter.export(original, recipe: edits,
                        options: ExportOptions(format: .jpeg, preserveHDR: false,
                                               preserveMetadata: false, preserveLocation: false, socialOptimized: true),
                        profile: profile)
                }.value
                shareURL = file.url
                shareItem = SharedPhoto(url: file.url)
            } catch {
                notify(error.localizedDescription)
            }
        }
    }

    @MainActor private func savePhoto() {
        guard let original, let reviewed, reviewed.report.accepted,
              reviewedRequest == recipe, reviewedAdaptive == adaptiveEnabled, !rendering else { return }
        let edits = reviewed.recipe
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


private struct SharedPhoto: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
