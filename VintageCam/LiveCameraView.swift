import AVFoundation
import CoreImage
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import MediaPlayer
import PhotosUI
import ImageIO

private enum CameraTool: String, CaseIterable, Identifiable {
    case flash = "Flash", exposure = "Exposición", timer = "Temporizador"
    case format = "Formato", filters = "Filtros", more = "Más"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .flash: return "bolt"
        case .exposure: return "plus.forwardslash.minus"
        case .timer: return "timer"
        case .format: return "aspectratio"
        case .filters: return "camera.filters"
        case .more: return "ellipsis.circle"
        }
    }
}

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
    @State private var showZoomHelp = false
    @State private var toolsOpen = false
    @State private var librarySelection: PhotosPickerItem?
    @State private var recentThumbnail: UIImage?
    @State private var selectedTool: CameraTool = .flash
    @State private var videoMode = false
    @State private var pinchStart: CGFloat?
    @State private var focusPoint: CGPoint?
    @State private var focusTask: Task<Void, Never>?
    @State private var holdTask: Task<Void, Never>?
    @State private var countdownTask: Task<Void, Never>?
    @State private var touchStart: CGPoint?
    @State private var touchBias: Double = 0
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
                    cameraToolbar
                        .frame(height: 48)
                        .padding(.horizontal, 12)
                    let aspect = recipe.crop.ratio.aspect ?? (3.0 / 4)
                    let previewHeight = min(geometry.size.width / aspect,
                                            max(0, geometry.size.height - 48 - 122))
                    let previewWidth = min(geometry.size.width, previewHeight * aspect)
                    Group {
                        if let frame = model.frame {
                            cameraPreview(frame)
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
                            if toolsOpen { cameraTools }
                            else if focusPoint == nil && !model.locked {
                                zoomControls.padding(.bottom, 14)
                            }
                        }
                    }
                    .frame(width: geometry.size.width)
                    Spacer(minLength: 0)
                    cameraDock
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
            focusTask?.cancel()
            holdTask?.cancel()
            reviewTask?.cancel()
            musicPlayer?.pause()
            if model.recording { model.stopVideo() }
            cancelCountdown()
            model.stop()
        }
    }

    private var cameraToolbar: some View {
        HStack {
            Menu {
                ForEach(model.capabilities.flash, id: \.self) { value in
                    Button {
                        flash = value
                        if value != .off { night = false }
                    } label: {
                        if flash == value { Label(value.title, systemImage: "checkmark") }
                        else { Text(value.title) }
                    }
                }
            } label: {
                Image(systemName: (night || burstEnabled ? CameraFlash.off : flash).symbol)
                    .foregroundStyle(flash == .on && !night && !burstEnabled ? Color.yellow : Color.white)
                    .frame(width: 44, height: 44)
            }
            .disabled(videoMode || burstEnabled || model.capabilities.flash.count < 2)
            .accessibilityLabel("Flash: \((night || burstEnabled ? CameraFlash.off : flash).title)")
            Spacer()
            Button {
                toolsOpen.toggle()
            } label: {
                Image(systemName: toolsOpen ? "chevron.down" : "chevron.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(toolsOpen ? Color.yellow : Color.white)
                    .frame(width: 60, height: 44)
            }
            .accessibilityLabel(toolsOpen ? "Ocultar controles" : "Mostrar controles")
            Spacer()
            Button {
                if previous != nil { confirmClose = true } else { dismiss() }
            } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Cerrar cámara")
        }
        .disabled(model.recording || videoBusy || countdown != nil)
    }

    private var cameraTools: some View {
        VStack(spacing: 8) {
            toolDetails
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(CameraTool.allCases) { tool in
                            Button {
                                selectedTool = tool
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: tool.symbol)
                                        .font(.system(size: 19, weight: .medium))
                                        .foregroundStyle(selectedTool == tool ? Color.black : Color.white)
                                        .frame(width: 42, height: 36)
                                        .background(selectedTool == tool ? Color.yellow : Color.white.opacity(0.12), in: Capsule())
                                    Text(tool.rawValue).font(.caption2)
                                        .foregroundStyle(selectedTool == tool ? Color.yellow : Color.white)
                                }
                            }
                            .buttonStyle(.plain)
                            .id(tool)
                            .accessibilityAddTraits(selectedTool == tool ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .scrollIndicators(.hidden)
                .onAppear { proxy.scrollTo(selectedTool, anchor: .center) }
                .onChange(of: selectedTool) { _, tool in
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(tool, anchor: .center) }
                }
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.86))
    }

    @ViewBuilder private var toolDetails: some View {
        switch selectedTool {
        case .flash:
            if videoMode {
                Text("Flash disponible en Foto").font(.caption).foregroundStyle(.secondary)
            } else if burstEnabled {
                Text("Desactiva la ráfaga en Más para usar el flash.").font(.caption)
            } else {
                HStack {
                    ForEach(model.capabilities.flash, id: \.self) { value in
                        toolChoice(value.title, selected: flash == value) {
                            flash = value
                            if value != .off { night = false }
                        }
                    }
                }
            }
        case .exposure:
            if model.capabilities.maxBias > model.capabilities.minBias {
                HStack {
                    Image(systemName: "sun.min")
                    Slider(value: Binding(get: { bias }, set: {
                        bias = $0
                        model.exposure(Float($0))
                    }), in: Double(model.capabilities.minBias)...Double(model.capabilities.maxBias))
                    .tint(.yellow)
                    .accessibilityLabel("Compensación de exposición")
                    Text(String(format: "%+.1f EV", bias)).font(.caption.monospacedDigit())
                    Button("Restablecer") { bias = 0; model.exposure(0) }
                        .font(.caption)
                }
                .padding(.horizontal, 12)
            } else { Text("Exposición no disponible").font(.caption) }
        case .timer:
            if videoMode { Text("Temporizador disponible en Foto").font(.caption) }
            else {
                HStack {
                    ForEach(CameraCountdown.choices, id: \.self) { seconds in
                        toolChoice(seconds == 0 ? "Apagado" : "\(seconds)s", selected: timer == seconds) { timer = seconds }
                    }
                }
            }
        case .format:
            HStack {
                ForEach(SocialRatio.allCases) { ratio in
                    toolChoice(ratio.title, selected: recipe.crop.ratio == ratio) { recipe.crop.ratio = ratio }
                }
            }
        case .filters:
            VStack {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(PhotoStyle.allCases) { style in
                            toolChoice(style.name, selected: recipe.lightroom == nil && recipe.style == style) {
                                recipe.lightroom = nil
                                recipe.style = style
                            }
                        }
                    }.padding(.horizontal, 12)
                }.scrollIndicators(.hidden)
                HStack {
                    Text("Intensidad").font(.caption)
                    Slider(value: $recipe.intensity, in: 0...1).tint(.yellow)
                    Text("\(Int(recipe.intensity * 100))%").font(.caption.monospacedDigit())
                }.padding(.horizontal, 12)
            }
        case .more:
            HStack {
                Menu {
                    Toggle("Cuadrícula", isOn: $gridEnabled)
                    Toggle("Nivel", isOn: $levelEnabled)
                    Toggle("Modo nocturno", isOn: $night).disabled(!model.capabilities.lowLightBoost)
                    Toggle("Ráfaga inteligente", isOn: $burstEnabled)
                    Button { toolsOpen = false; showAssistantSettings = true } label: {
                        Label("Asistente de cámara", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    Label("Ajustes de cámara", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.medium))
                }
            }
        }
    }

    private func toolChoice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.semibold))
                .padding(.horizontal, 10).frame(minHeight: 30)
                .foregroundStyle(selected ? Color.black : Color.white)
                .background(selected ? Color.yellow : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var cameraDock: some View {
        VStack(spacing: 0) {
            ZStack {
                if videoMode {
                    modeButton("Foto", selected: false) { videoMode = false }.offset(x: 76)
                } else {
                    modeButton("Video", selected: false) { videoMode = true }.offset(x: -76)
                }
                modeButton(videoMode ? "Video" : "Foto", selected: true) { toolsOpen.toggle() }
            }
            .frame(height: 34)
            .gesture(DragGesture(minimumDistance: 20).onEnded { value in
                guard !model.recording, !videoBusy else { return }
                if abs(value.translation.width) > abs(value.translation.height) {
                    toolsOpen = false
                    videoMode = value.translation.width < 0
                } else if abs(value.translation.height) > 30 {
                    toolsOpen = value.translation.height < 0
                }
            })
            HStack {
                PhotosPicker(selection: $librarySelection, matching: .images) {
                    Group {
                        if let recentThumbnail {
                            Image(uiImage: recentThumbnail).resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo.on.rectangle")
                                .font(.system(size: 20))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(.white.opacity(0.14))
                        }
                    }
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(width: 52, height: 60)
                }
                .disabled(model.recording || videoBusy || countdown != nil)
                .accessibilityLabel("Abrir fototeca")
                Spacer()
                Button {
                    toolsOpen = false
                    if videoMode {
                        if model.recording { videoBusy = true; model.stopVideo() }
                        else { showVideoModes = true }
                    } else if countdown != nil { cancelCountdown() }
                    else { startCapture() }
                } label: {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 3).frame(width: 66, height: 66)
                        if videoMode {
                            if model.recording {
                                RoundedRectangle(cornerRadius: 5).fill(.red).frame(width: 28, height: 28)
                            } else { Circle().fill(.red).frame(width: 54, height: 54) }
                        } else if let countdown { Text("\(countdown)").font(.title.bold()) }
                        else if model.capturing || reviewing { ProgressView() }
                        else { Circle().fill(.white).frame(width: 54, height: 54) }
                    }
                }
                .disabled(model.frame == nil || model.capturing || reviewing || videoBusy)
                .accessibilityLabel(videoMode ? (model.recording ? "Detener video" : "Grabar video") :
                    (countdown != nil ? "Cancelar temporizador" : "Tomar foto"))
                Spacer()
                Button {
                    cancelCountdown()
                    bias = 0
                    model.switchCamera()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.14), in: Circle())
                        .frame(width: 52, height: 60)
                }
                .disabled(model.recording || videoBusy || countdown != nil)
                .accessibilityLabel("Cambiar cámara")
            }
            .frame(height: 72)
        }
        .disabled(videoBusy || model.recording && !videoMode)
    }

    private func modeButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? .yellow : .white.opacity(0.8))
                .frame(minWidth: 60, minHeight: 32)
        }
        .disabled(model.recording || videoBusy || countdown != nil)
        .accessibilityAddTraits(selected ? .isSelected : [])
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

    private var zoomControls: some View {
        HStack(spacing: 4) {
            ForEach(model.zoomChoices, id: \.self) { value in
                let selected = abs(model.zoom - value) < 0.05
                Button { model.setZoom(value) } label: {
                    Text(selected ? ZoomFormatting.label(value) : ZoomFormatting.label(value).replacingOccurrences(of: "×", with: ""))
                        .font(.system(size: selected ? 13 : 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(selected ? Color.yellow : Color.white)
                        .frame(width: selected ? 40 : 32, height: selected ? 40 : 32)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .accessibilityLabel("Zoom \(ZoomFormatting.label(value))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if !model.zoomChoices.contains(where: { abs($0-model.zoom) < 0.05 }) {
                Text(ZoomFormatting.label(model.zoom))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.yellow)
                    .padding(8)
                    .background(.black.opacity(0.55), in: Capsule())
            }
            if model.zoomQuality.quality(at: model.zoom) == .digital {
                Button { showZoomHelp = true } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .padding(8)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .accessibilityLabel("Posible pérdida de detalle al ampliar")
            }
        }
        .alert("Zoom digital", isPresented: $showZoomHelp) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text("El aumento digital puede reducir el detalle de la imagen.")
        }
    }

    private func cameraPreview(_ frame: UIImage) -> some View {
        GeometryReader { geo in
            let size = geo.size
            let scale = max(size.width / max(1, frame.size.width),
                            size.height / max(1, frame.size.height))
            let imageSize = CGSize(width: frame.size.width * scale, height: frame.size.height * scale)
            ZStack {
                Image(uiImage: frame).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height).clipped()
                if gridEnabled {
                    Path { path in
                        for fraction in [CGFloat(1.0/3), CGFloat(2.0/3)] {
                            path.move(to: CGPoint(x: size.width*fraction, y: 0))
                            path.addLine(to: CGPoint(x: size.width*fraction, y: size.height))
                            path.move(to: CGPoint(x: 0, y: size.height*fraction))
                            path.addLine(to: CGPoint(x: size.width, y: size.height*fraction))
                        }
                    }
                    .stroke(.white.opacity(0.55), lineWidth: 0.75)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                if levelEnabled {
                    CameraLevelOverlay()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
                if let point = focusPoint {
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(.yellow, lineWidth: 1.5)
                        .frame(width: 62, height: 62)
                        .position(point)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topLeading) {
                if let previous {
                    Button("Usar foto anterior") { accept(previous) }
                        .font(.caption.weight(.semibold))
                        .padding(8)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(8)
                }
            }
            .overlay(alignment: .top) {
                if guideEnabled, let hint = model.guidance {
                    CompositionGuideBadge(hint: hint, allowZoom: zoomSuggestions) { value in
                        model.setZoom(value)
                    }
                    .padding(.top, 12)
                }
            }
            .overlay(alignment: .bottom) {
                if focusPoint == nil {
                    VStack(spacing: 4) {
                        if model.darkFace && lightEnabled {
                            Label("Busca luz frente al rostro", systemImage: "sun.max")
                        }
                        if model.motionRisk {
                            Label("Mantén el teléfono firme", systemImage: "hand.raised")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .padding(9)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.bottom, 12)
                    .opacity(model.darkFace && lightEnabled || model.motionRisk ? 1 : 0)
                    .allowsHitTesting(false)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .gesture(MagnificationGesture().onChanged { magnification in
                if pinchStart == nil { pinchStart = model.zoom }
                model.setZoom((pinchStart ?? model.zoom) * magnification)
            }.onEnded { _ in pinchStart = nil })
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard size.width > 0, size.height > 0 else { return }
                    if touchStart == nil {
                        let point = value.startLocation
                        touchStart = point
                        touchBias = bias
                        focusPoint = point
                        focusTask?.cancel()
                        holdTask?.cancel()
                        let x = (point.x + (imageSize.width - size.width) / 2) / max(1, imageSize.width)
                        let y = (point.y + (imageSize.height - size.height) / 2) / max(1, imageSize.height)
                        model.focus(CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y))))
                        if model.capabilities.canLock {
                            holdTask = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(0.7))
                                if !Task.isCancelled { model.lockFocus() }
                            }
                        }
                    }
                    let distance = hypot(value.translation.width, value.translation.height)
                    if distance > 10 { holdTask?.cancel() }
                    if abs(value.translation.height) > 8 {
                        let proposed = touchBias - Double(value.translation.height / 90)
                        bias = min(Double(model.capabilities.maxBias), max(Double(model.capabilities.minBias), proposed))
                        model.exposure(Float(bias))
                    }
                }
                .onEnded { _ in
                    touchStart = nil
                    holdTask?.cancel()
                    focusTask?.cancel()
                    focusTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(3))
                        if !Task.isCancelled && !model.locked { focusPoint = nil }
                    }
                })
            .overlay(alignment: .bottom) {
                if focusPoint != nil || model.locked {
                    VStack(spacing: 4) {
                        if model.locked { Text("AE/AF bloqueado").font(.caption.weight(.semibold)) }
                        if model.capabilities.maxBias > model.capabilities.minBias {
                            HStack {
                                Image(systemName: "sun.min")
                                Slider(value: Binding(get: { bias }, set: {
                                    bias = $0
                                    model.exposure(Float($0))
                                }), in: Double(model.capabilities.minBias)...Double(model.capabilities.maxBias))
                                Text(String(format: "%+.1f EV", bias)).font(.caption.monospacedDigit())
                            }
                            .accessibilityLabel("Compensación de exposición")
                        }
                    }
                    .padding(10)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    .padding(8)
                }
            }
            .position(x: geo.size.width/2, y: geo.size.height/2)
        }
    }
}
