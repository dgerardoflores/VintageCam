import AVFoundation
import CoreImage
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import MediaPlayer
import PhotosUI
import ImageIO

private struct PendingSharpnessPhoto: Identifiable {
    let id = UUID()
    let data: Data
    let recipe: EditRecipe
    let thumbnail: CGImage?
    var warning = "La foto podría estar movida"
}

struct LiveCameraView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = CameraViewModel()
    @State private var recipe: EditRecipe
    @AppStorage("cameraGridEnabled") private var gridEnabled = true
    @AppStorage("cameraLevelEnabled") private var levelEnabled = true
    @AppStorage("compositionGuideEnabled") private var guideEnabled = false
    @AppStorage("captureSharpnessEnabled") private var sharpnessEnabled = true
    @AppStorage("faceLightGuideEnabled") private var lightEnabled = true
    @AppStorage("eyeCheckEnabled") private var eyesEnabled = true
    @AppStorage("smartBurstEnabled") private var burstEnabled = false
    @AppStorage("compositionZoomSuggestions") private var zoomSuggestions = true
    @State private var showAssistantSettings = false
    @State private var toolsOpen = false
    @State private var librarySelection: PhotosPickerItem?
    @State private var recentThumbnail: UIImage?
    @State private var selectedTool: CameraTool = .flash
    @State private var videoMode = false
    @State private var countdownTask: Task<Void, Never>?
    @State private var bias: Double = 0
    @State private var flash: CameraFlash = .auto
    @State private var night = false
    @State private var timer = 0
    @State private var countdown: Int?
    @State private var captureError: String?
    @State private var reviewTask: Task<Void, Never>?
    @State private var reviewing = false
    @State private var review: PendingSharpnessPhoto?
    @State private var reviewChoices: [PendingSharpnessPhoto] = []
    @State private var previous: PendingSharpnessPhoto?
    @State private var captureRecipe: EditRecipe?
    @State private var confirmClose = false
    @State private var showVideoModes = false
    @State private var showMusicSources = false
    @State private var showLibrary = false
    @State private var showFiles = false
    @State private var pendingVideoMode: VideoAudioMode = .music
    @State private var selectedMusic: URL?
    @State private var musicPlayer: AVPlayer?
    @State private var videoBusy = false
    @State private var videoMessage: String?
    @State private var editingVideo: VideoProject?
    @State private var videoRecipe = EditRecipe()
    @State private var videoProfile: VideoColorProfile?
    let adaptive: Bool
    let onPhoto: (Data, EditRecipe) -> Void

    init(recipe: EditRecipe, adaptive: Bool, onPhoto: @escaping (Data, EditRecipe) -> Void) {
        _recipe = State(initialValue: recipe)
        self.adaptive = adaptive
        self.onPhoto = onPhoto
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 0) {
                    CameraToolbar(model: model, toolsOpen: $toolsOpen, flash: $flash, night: $night,
                                  videoMode: videoMode, videoBusy: videoBusy, burstEnabled: burstEnabled,
                                  countdown: countdown) {
                        if previous != nil { confirmClose = true } else { dismiss() }
                    }
                        .frame(height: 48)
                        .padding(.horizontal, 12)
                    let aspect = recipe.crop.ratio.aspect ?? (3.0 / 4)
                    let previewHeight = min(geometry.size.width / aspect,
                                            max(0, geometry.size.height - 48 - 122))
                    let previewWidth = min(geometry.size.width, previewHeight * aspect)
                    Group {
                        if let frame = model.frame {
                            CameraPreviewView(frame: frame, model: model, gridEnabled: gridEnabled,
                                levelEnabled: levelEnabled, guideEnabled: guideEnabled,
                                zoomSuggestions: zoomSuggestions, lightEnabled: lightEnabled,
                                showZoom: !toolsOpen, bias: $bias,
                                onPrevious: previous == nil ? nil : { if let previous { accept(previous) } })
                        } else {
                            ZStack {
                                Color.black
                                if let error = model.error {
                                    VStack(spacing: 12) {
                                        Text(error).multilineTextAlignment(.center)
                                        Button("Abrir Ajustes") {
                                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                                UIApplication.shared.open(url)
                                            }
                                        }
                                    }.padding()
                                } else { ProgressView() }
                            }
                        }
                    }
                    .frame(width: previewWidth, height: previewHeight)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        if model.frame != nil {
                            if toolsOpen {
                                CameraToolsPanel(model: model, selectedTool: $selectedTool, recipe: $recipe,
                                    flash: $flash, night: $night, timer: $timer, bias: $bias,
                                    gridEnabled: $gridEnabled, levelEnabled: $levelEnabled,
                                    burstEnabled: $burstEnabled, videoMode: videoMode, onAssistant: {
                                        toolsOpen = false
                                        showAssistantSettings = true
                                    })
                            }
                        }
                    }
                    .frame(width: geometry.size.width)
                    Spacer(minLength: 0)
                    CameraDock(model: model, videoMode: $videoMode, toolsOpen: $toolsOpen,
                        librarySelection: $librarySelection, recentThumbnail: recentThumbnail,
                        countdown: countdown, videoBusy: videoBusy, reviewing: reviewing,
                        onCapture: startCapture, onCancelCountdown: cancelCountdown,
                        onStartVideo: { showVideoModes = true },
                        onStopVideo: { videoBusy = true; model.stopVideo() },
                        onSwitchCamera: { cancelCountdown(); bias = 0; model.switchCamera() })
                        .frame(height: 122)
                        .padding(.horizontal, 16)
                }
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(model.recording || videoBusy)
        .sheet(item: $editingVideo, onDismiss: {
            Task { await model.start(recipe: recipe, adaptive: adaptive) }
        }) { project in
            NavigationStack {
                VideoEditorView(project: project)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Listo") { editingVideo = nil }
                        }
                    }
            }
            .interactiveDismissDisabled()
        }
        .confirmationDialog("Audio del video", isPresented: $showVideoModes, titleVisibility: .visible) {
            Button("Solo micrófono") { beginVideo(.microphone, music: nil) }
            Button("Solo música") { pendingVideoMode = .music; showMusicSources = true }
            Button("Música + micrófono") { pendingVideoMode = .both; showMusicSources = true }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Elige el audio que quieres incluir en el archivo final.")
        }
        .confirmationDialog("Elegir música", isPresented: $showMusicSources, titleVisibility: .visible) {
            Button("Biblioteca del iPhone") {
                Task { @MainActor in
                    let status = await MPMediaLibrary.requestAuthorization()
                    if status == .authorized { showLibrary = true }
                    else { videoMessage = "Permite el acceso a la biblioteca o elige un archivo en Archivos." }
                }
            }
            Button("Archivos") { showFiles = true }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Las canciones protegidas no se pueden incorporar al video.")
        }
        .sheet(isPresented: $showLibrary) {
            MusicLibraryPicker { url in
                showLibrary = false
                if let url { beginVideo(pendingVideoMode, music: url) }
                else { videoMessage = "No se seleccionó una pista utilizable. Prueba con un archivo sin protección." }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result {
                do {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        .appendingPathExtension(url.pathExtension.isEmpty ? "m4a" : url.pathExtension)
                    try FileManager.default.copyItem(at: url, to: copy)
                    beginVideo(pendingVideoMode, music: copy)
                } catch { videoMessage = error.localizedDescription }
            }
        }
        .alert("Video", isPresented: Binding(get: { videoMessage != nil }, set: { if !$0 { videoMessage = nil } })) {
            Button("Aceptar", role: .cancel) { videoMessage = nil }
        } message: { Text(videoMessage ?? "") }
        .confirmationDialog("Tienes una foto anterior sin confirmar", isPresented: $confirmClose) {
            if let previous { Button("Usar foto anterior") { accept(previous) } }
            Button("Descartar y cerrar", role: .destructive) { dismiss() }
            Button("Cancelar", role: .cancel) {}
        }
        .sheet(item: $review) { photo in
            NavigationStack {
                VStack(spacing: 20) {
                    if let image = photo.thumbnail {
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                            .frame(maxHeight: 360)
                    }
                    Text(photo.warning)
                        .font(.headline)
                    Text("Revisa la imagen antes de decidir.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Repetir foto") {
                        previous = photo
                        review = nil
                    }.buttonStyle(.borderedProminent)
                    Button("Usar esta foto") { accept(photo) }
                    if reviewChoices.count > 1 {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(reviewChoices) { alternative in
                                    Button { accept(alternative) } label: {
                                        if let image = alternative.thumbnail {
                                            Image(decorative: image, scale: 1).resizable().scaledToFill()
                                                .frame(width: 72, height: 72).clipped()
                                        }
                                    }
                                    .accessibilityLabel("Usar toma alternativa")
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .interactiveDismissDisabled()
        }
        .alert("No se pudo tomar la foto", isPresented: Binding(
            get: { captureError != nil }, set: { if !$0 { captureError = nil } })) {
            Button("Aceptar", role: .cancel) { captureError = nil }
        } message: { Text(captureError ?? "") }
        .onChange(of: model.capabilities.flash) { _, supported in
            if !supported.contains(flash) {
                flash = supported.contains(.auto) ? .auto : .off
            }
            model.captureOptions(flash: flash, night: night)
        }
        .onChange(of: model.capabilities.lowLightBoost) { _, available in
            if !available && night { night = false }
        }
        .onChange(of: librarySelection) { _, item in
            guard let item else { return }
            Task { @MainActor in
                defer { librarySelection = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        captureError = "No se pudo abrir la foto seleccionada."
                        return
                    }
                    updateRecentThumbnail(data)
                    onPhoto(data, recipe)
                    dismiss()
                } catch { captureError = error.localizedDescription }
            }
        }
        .onChange(of: videoMode) { _, enabled in
            toolsOpen = false
            model.setVideoZoomLimit(enabled)
        }
        .onChange(of: flash) { _, _ in model.captureOptions(flash: flash, night: night) }
        .onChange(of: night) { _, enabled in
            if enabled { flash = .off }
            model.captureOptions(flash: flash, night: enabled)
        }
        .sheet(isPresented: $showAssistantSettings) { CameraAssistantSettingsView() }

        .onChange(of: lightEnabled) { _, enabled in model.setLightEnabled(enabled) }
        .onChange(of: sharpnessEnabled) { _, enabled in model.setSharpnessEnabled(enabled) }
        .onChange(of: guideEnabled) { _, _ in
            model.setGuide(enabled: guideEnabled, zoomSuggestions: zoomSuggestions)
        }
        .onChange(of: zoomSuggestions) { _, _ in
            model.setGuide(enabled: guideEnabled, zoomSuggestions: zoomSuggestions)
        }
        .task {
            if let url = recentThumbnailURL, let data = try? Data(contentsOf: url) {
                recentThumbnail = UIImage(data: data)
            }
            model.setLightEnabled(lightEnabled)
            model.setSharpnessEnabled(sharpnessEnabled)
            model.setGuide(enabled: guideEnabled, zoomSuggestions: zoomSuggestions)
            model.videoStarted = { profile in
                videoProfile = VideoColorProfile(profile)
                videoBusy = false
                musicPlayer?.play()
            }
            model.videoFinished = { result in finishVideo(result) }
            model.captureResult = { result in
                switch result {
                case .success(let data): reviewCapture(data)
                case .failure(let error): captureError = error.localizedDescription
                }
            }
            await model.start(recipe: recipe, adaptive: adaptive)
        }
        .onChange(of: recipe) { _, value in model.update(value, adaptive: adaptive) }
        .onDisappear {
            reviewTask?.cancel()
            musicPlayer?.pause()
            if model.recording { model.stopVideo() }
            cancelCountdown()
            model.stop()
        }
    }

    private func beginVideo(_ mode: VideoAudioMode, music: URL?) {
        guard !videoBusy, !model.recording else { return }
        videoBusy = true
        videoRecipe = recipe
        videoProfile = nil
        Task { @MainActor in
            if mode.usesMicrophone {
                let allowed = await AVAudioApplication.requestRecordPermission()
                guard allowed else {
                    videoBusy = false
                    videoMessage = "Activa el permiso del micrófono en Ajustes para grabar sonido."
                    return
                }
            }
            if mode.usesMusic {
                guard let music else { videoBusy = false; return }
                do {
                    let asset = AVURLAsset(url: music)
                    guard try await !asset.load(.hasProtectedContent),
                          try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
                        throw VideoAudioExporter.Failure.unavailable
                    }
                    selectedMusic = music
                    musicPlayer = AVPlayer(url: music)
                    musicPlayer?.volume = mode == .both ? 0.35 : 1
                } catch {
                    videoBusy = false
                    videoMessage = error.localizedDescription
                    return
                }
            } else { selectedMusic = nil; musicPlayer = nil }
            pendingVideoMode = mode
            model.startVideo(mode)
        }
    }

    private func finishVideo(_ result: Result<URL, Error>) {
        musicPlayer?.pause()
        musicPlayer = nil
        videoBusy = true
        let music = selectedMusic
        let mode = pendingVideoMode
        Task { @MainActor in
            defer { videoBusy = false; selectedMusic = nil }
            do {
                let raw = try result.get()
                var musicCopy: URL?
                if mode.usesMusic, let music {
                    musicCopy = try await VideoAudioExporter.copyMusic(music)
                }
                defer { if let musicCopy { try? FileManager.default.removeItem(at: musicCopy) } }
                let project = try await VideoProjectStore.shared.create(from: raw, recipe: videoRecipe,
                    profile: videoProfile, music: musicCopy, audioMode: mode)
                try? FileManager.default.removeItem(at: raw)
                model.stop()
                editingVideo = project
            } catch { videoMessage = error.localizedDescription }
        }
    }

    private func startCapture() {
        guard countdown == nil, !model.capturing, !reviewing else { return }
        captureRecipe = recipe
        let duration = timer
        let burst = burstEnabled
        guard duration > 0 else { model.capture(burst: burst); return }
        countdown = duration
        countdownTask = Task { @MainActor in
            let ready = await CameraCountdown.run(seconds: duration) { countdown = $0 }
            guard ready, !Task.isCancelled else { return }
            countdown = nil
            countdownTask = nil
            model.capture(burst: burst)
        }
    }

    private var recentThumbnailURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("VintageCamRecentCapture.jpg")
    }

    private func updateRecentThumbnail(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 160
              ] as CFDictionary) else { return }
        let thumbnail = UIImage(cgImage: image)
        recentThumbnail = thumbnail
        if let url = recentThumbnailURL, let bytes = thumbnail.jpegData(compressionQuality: 0.75) {
            try? bytes.write(to: url, options: .atomic)
        }
    }

    private func accept(_ photo: PendingSharpnessPhoto) {
        review = nil
        reviewChoices = []
        previous = nil
        updateRecentThumbnail(photo.data)
        onPhoto(photo.data, photo.recipe)
        dismiss()
    }

    private func reviewCapture(_ frames: [Data]) {
        guard let first = frames.first else { captureError = "No se recibió ninguna foto."; return }
        let capturedRecipe = captureRecipe ?? recipe
        let checkEyes = eyesEnabled
        let checkBlur = sharpnessEnabled
        if !checkEyes && !checkBlur && frames.count == 1 {
            accept(PendingSharpnessPhoto(data: first, recipe: capturedRecipe, thumbnail: nil))
            return
        }
        reviewing = true
        reviewTask = Task { @MainActor in
            let candidates = await Task.detached(priority: .userInitiated) {
                frames.map { CaptureAssistance.evaluate($0, checkEyes: checkEyes) }
                    .sorted { $0.rank > $1.rank }
            }.value
            guard !Task.isCancelled else { return }
            reviewing = false
            guard let best = candidates.first else { return }
            func pending(_ candidate: AssistedCandidate) -> PendingSharpnessPhoto {
                let warning = candidate.eyes == .likelyClosed && checkEyes
                    ? "Alguien podría tener los ojos cerrados" : "La foto podría estar movida"
                return PendingSharpnessPhoto(data: candidate.data, recipe: capturedRecipe,
                                             thumbnail: candidate.thumbnail, warning: warning)
            }
            let photo = pending(best)
            if (checkEyes && best.eyes == .likelyClosed) || (checkBlur && best.sharpness.verdict == .likelyBlurred) {
                reviewChoices = candidates.map(pending)
                review = photo
            } else { accept(photo) }
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

}
