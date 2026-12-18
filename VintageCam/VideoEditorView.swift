import AVKit
import PhotosUI
import SwiftUI

struct VideoLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var projects: [VideoProject] = []
    @State private var selection: PhotosPickerItem?
    @State private var importing = false
    @State private var error: String?
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if projects.isEmpty { Text("Tus proyectos de video aparecerán aquí.").foregroundStyle(.secondary) }
                ForEach(projects) { project in
                    NavigationLink(value: project.id) {
                        VStack(alignment: .leading) {
                            Text(project.created.formatted(date: .abbreviated, time: .shortened))
                            Text("\(project.versions.count) versiones").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Videos")
            .navigationDestination(for: UUID.self) { id in
                if let project = projects.first(where: { $0.id == id }) { VideoEditorView(project: project) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    PhotosPicker(selection: $selection, matching: .videos) {
                        if importing { ProgressView() } else { Label("Importar video", systemImage: "plus") }
                    }.disabled(importing)
                }
            }
            .task { projects = await VideoProjectStore.shared.list() }
            .onChange(of: selection) { _, item in
                guard let item else { return }
                importing = true
                Task { @MainActor in
                    defer { importing = false; selection = nil }
                    do {
                        guard let video = try await item.loadTransferable(type: ImportedVideo.self) else {
                            throw VideoAudioExporter.Failure.unavailable
                        }
                        defer { try? FileManager.default.removeItem(at: video.url) }
                        let project = try await VideoProjectStore.shared.create(from: video.url)
                        projects = await VideoProjectStore.shared.list()
                        path.append(project.id)
                    } catch { self.error = error.localizedDescription }
                }
            }
            .alert("Video", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Aceptar", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
}

struct VideoEditorView: View {
    let project: VideoProject
    @State private var edits: VideoEdits
    @State private var player = AVPlayer()
    @State private var original: URL?
    @State private var music: URL?
    @State private var exporting = false
    @State private var message: String?
    @State private var versions: [String]
    @State private var viewing: URL?

    init(project: VideoProject) {
        self.project = project
        _edits = State(initialValue: project.edits)
        _versions = State(initialValue: project.versions)
    }

    var body: some View {
        VStack(spacing: 12) {
            VideoPlayer(player: player)
                .frame(minHeight: 180, maxHeight: .infinity)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Recorte").font(.headline)
                    HStack {
                        Text("Inicio")
                        Slider(value: Binding(get: { edits.start }, set: { edits.start = min($0, edits.end - 0.01) }), in: 0...0.99)
                    }
                    HStack {
                        Text("Final")
                        Slider(value: Binding(get: { edits.end }, set: { edits.end = max($0, edits.start + 0.01) }), in: 0.01...1)
                    }
                    Picker("Velocidad", selection: $edits.speed) {
                        ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { Text("\($0, specifier: "%g")×").tag($0) }
                    }.pickerStyle(.segmented)
                    Picker("Filtro", selection: $edits.recipe.style) {
                        ForEach(PhotoStyle.allCases) { Text($0.name).tag($0) }
                    }.pickerStyle(.menu)
                    HStack {
                        Text("Intensidad")
                        Slider(value: $edits.recipe.intensity, in: 0...1)
                    }
                    HStack {
                        Text("Exposición")
                        Slider(value: $edits.recipe.settings.exposure, in: -2...2)
                    }
                    HStack {
                        Text("Calidez")
                        Slider(value: $edits.recipe.settings.warmth, in: -1...1)
                    }
                    if project.audioMode != .music {
                        HStack {
                            Text(project.audioMode == .both ? "Micrófono" : "Volumen")
                            Slider(value: $edits.volume, in: 0...1)
                        }
                    }
                    if music != nil {
                        HStack {
                            Text("Música")
                            Slider(value: $edits.musicVolume, in: 0...1)
                        }
                    }
                    Picker("Formato de salida", selection: $edits.format) {
                        ForEach(SocialRatio.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.menu)
                    HStack {
                        Button("Restablecer") { edits = VideoEdits() }
                        Spacer()
                        Menu("Original y versiones") {
                            if let original { Button("Ver original") { viewing = original } }
                            ForEach(Array(versions.enumerated()), id: \.element) { index, name in
                                Button("Versión \(index + 1)") {
                                    Task { viewing = await VideoProjectStore.shared.version(project.id, name: name) }
                                }
                            }
                        }
                    }
                    Button {
                        export()
                    } label: {
                        HStack {
                            if exporting { ProgressView() }
                            Text("Guardar video filtrado en Fotos").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(exporting || original == nil)
                }.padding()
            }.frame(maxHeight: 360)
        }
        .onChange(of: edits.recipe.style) { _, _ in edits.recipe.lightroom = nil }
        .navigationTitle("Editar video")
        .task {
            music = await VideoProjectStore.shared.music(project.id)
            original = await VideoProjectStore.shared.original(project.id)
        }
        .task(id: VideoPreviewRequest(url: original, edits: edits)) {
            guard let original else { return }
            let current = edits
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            try? await VideoProjectStore.shared.update(project.id, edits: current)
            do {
                let prepared = try await VideoRender.prepare(original, music: music, edits: current, preview: true)
                let item = AVPlayerItem(asset: prepared.asset)
                item.videoComposition = prepared.video
                item.audioMix = prepared.mix
                guard !Task.isCancelled else { return }
                player.replaceCurrentItem(with: item)
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
        .onDisappear {
            player.pause()
            let current = edits
            Task { try? await VideoProjectStore.shared.update(project.id, edits: current) }
        }
        .alert("Video", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Aceptar", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
        .sheet(item: Binding<VideoPlaybackItem?>(
            get: { viewing.map { VideoPlaybackItem(url: $0) } },
            set: { if $0 == nil { viewing = nil } })) { item in
                NavigationStack {
                    VideoPlayer(player: AVPlayer(url: item.url))
                        .navigationTitle("Vista previa")
                        .toolbar { ShareLink(item: item.url) }
                }
            }
    }

    private func export() {
        guard let original, !exporting else { return }
        let current = edits
        exporting = true
        Task { @MainActor in
            defer { exporting = false }
            do {
                let output = try await VideoRender.export(original, music: music, edits: current)
                defer { try? FileManager.default.removeItem(at: output) }
                let version = try await VideoProjectStore.shared.addVersion(project.id, from: output, edits: current)
                versions.append(version.lastPathComponent)
                do {
                    try await VideoAudioExporter.save(version)
                    message = "Versión guardada en Fotos y en el proyecto."
                } catch {
                    message = "Versión guardada en el proyecto. No se pudo guardar en Fotos: \(error.localizedDescription)"
                }
            } catch { message = error.localizedDescription }
        }
    }
}

private struct VideoPlaybackItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct VideoPreviewRequest: Equatable {
    let url: URL?
    let edits: VideoEdits
}
