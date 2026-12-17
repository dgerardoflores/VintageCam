import AVFoundation
import CoreImage
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import MediaPlayer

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
                VStack(spacing: 12) {
                    HStack {
                        Button {
                            if previous != nil { confirmClose = true } else { dismiss() }
                        } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                        }.disabled(model.recording || videoBusy).accessibilityLabel("Cerrar cámara")
                        Spacer()
                        Text("Cámara").font(.headline)
                        Spacer()
                        Button { gridEnabled.toggle() } label: {
                            Image(systemName: gridEnabled ? "grid" : "grid.circle")
                                .frame(width: 44, height: 44)
                                .foregroundStyle(gridEnabled ? .yellow : .white)
                        }
                        .accessibilityLabel(gridEnabled ? "Ocultar cuadrícula" : "Mostrar cuadrícula")
                        .accessibilityAddTraits(gridEnabled ? .isSelected : [])
                        Button { levelEnabled.toggle() } label: {
                            Image(systemName: "gyroscope").frame(width: 44, height: 44)
                                .foregroundStyle(levelEnabled ? .yellow : .white)
                        }
                        .accessibilityLabel(levelEnabled ? "Ocultar nivel" : "Mostrar nivel")
                        .accessibilityAddTraits(levelEnabled ? .isSelected : [])
                        Button { showAssistantSettings = true } label: {
                            Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                                .foregroundStyle(guideEnabled ? .yellow : .white)
                        }.accessibilityLabel("Configuración del asistente")
                        Button {
                            cancelCountdown()
                            bias = 0
                            model.switchCamera()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera").frame(width: 44, height: 44)
                        }.accessibilityLabel("Cambiar cámara")
                    }
                    .disabled(model.recording || videoBusy)
                    if let frame = model.frame {
                        cameraPreview(frame)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.06))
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
                        }.frame(maxHeight: .infinity)
                    }
                    captureControls
                    if let previous {
                        Button("Usar foto anterior") { accept(previous) }
                            .font(.caption.weight(.semibold))
                    }
                    zoomControls
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(PhotoStyle.allCases) { style in
                                Button {
                                    recipe.lightroom = nil
                                    recipe.style = style
                                } label: {
                                    Text(style.name).font(.caption.weight(.medium))
                                        .padding(.horizontal, 12).frame(height: 36)
                                        .background(recipe.lightroom == nil && recipe.style == style ? .white.opacity(0.25) : .white.opacity(0.08),
                                                    in: Capsule())
                                }
                            }
                        }
                    }.scrollIndicators(.hidden)
                    .disabled(model.recording || videoBusy)
                    HStack {
                        Text("Intensidad").font(.caption)
                        Slider(value: $recipe.intensity, in: 0...1)
                            .accessibilityLabel("Intensidad del filtro en vivo")
                        Text("\(Int(recipe.intensity * 100)) %").font(.caption.monospacedDigit())
                    }.disabled(model.recording || videoBusy)
                    HStack {
                        Text("Formato").font(.caption)
                        Spacer()
                        Picker("Formato", selection: $recipe.crop.ratio) {
                            ForEach(SocialRatio.allCases) { ratio in Text(ratio.title).tag(ratio) }
                        }.pickerStyle(.menu)
                    }.disabled(model.recording || videoBusy)
                    HStack(spacing: 24) {
                    Button {
                        if countdown != nil { cancelCountdown() } else { startCapture() }
                    } label: {
                        ZStack {
                            Circle().stroke(.white, lineWidth: 3).frame(width: 66, height: 66)
                            if let countdown { Text("\(countdown)").font(.title.bold()) }
                            else if model.capturing || reviewing { ProgressView() }
                            else { Circle().fill(.white).frame(width: 54, height: 54) }
                        }
                    }
                    .disabled(model.frame == nil || model.capturing || reviewing || model.recording || videoBusy)
                    .accessibilityLabel(countdown == nil ? "Tomar foto" : "Cancelar temporizador")
                    Button {
                        if model.recording { videoBusy = true; model.stopVideo() }
                        else { showVideoModes = true }
                    } label: {
                        Image(systemName: model.recording ? "stop.circle.fill" : "video.circle")
                            .font(.system(size: 36))
                            .foregroundStyle(model.recording ? Color.red : Color.white)
                            .frame(width: 48, height: 48)
                    }
                    .disabled(model.frame == nil || model.capturing || reviewing || videoBusy || countdown != nil)
                    .accessibilityLabel(model.recording ? "Detener video" : "Grabar video")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, max(8, geometry.safeAreaInsets.bottom / 2))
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

    private var captureControls: some View {
        HStack(spacing: 20) {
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
                Image(systemName: flash.symbol).frame(width: 44, height: 44)
            }
            .disabled(model.capabilities.flash.count < 2)
            .accessibilityLabel("Flash: \(flash.title)")
            Button { night.toggle() } label: {
                Image(systemName: night ? "moon.stars.fill" : "moon.stars")
                    .foregroundStyle(night ? Color.yellow : Color.white)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(night ? "Desactivar modo nocturno" : "Activar modo nocturno")
            Menu {
                ForEach([0, 3, 10], id: \.self) { seconds in
                    Button { timer = seconds } label: {
                        if timer == seconds { Label(seconds == 0 ? "Apagado" : "\(seconds) segundos", systemImage: "checkmark") }
                        else { Text(seconds == 0 ? "Apagado" : "\(seconds) segundos") }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "timer")
                    if timer > 0 { Text("\(timer)s").font(.caption.monospacedDigit()) }
                }.frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(timer == 0 ? "Temporizador apagado" : "Temporizador de \(timer) segundos")
            Button { burstEnabled.toggle() } label: {
                Label(burstEnabled ? "Ráfaga · sin flash" : "Ráfaga", systemImage: "square.stack.3d.up")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(burstEnabled ? Color.yellow : Color.white)
            }
            .accessibilityAddTraits(burstEnabled ? .isSelected : [])
            Spacer()
            Text(model.capabilities.heif ? "HEIF" : "JPEG")
                .font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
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
        guard timer > 0 else { model.capture(burst: burstEnabled); return }
        let duration = timer
        countdown = duration
        countdownTask = Task { @MainActor in
            for remaining in stride(from: duration, through: 1, by: -1) {
                guard !Task.isCancelled else { return }
                countdown = remaining
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled else { return }
            countdown = nil
            countdownTask = nil
            model.capture(burst: burstEnabled)
        }
    }

    private func accept(_ photo: PendingSharpnessPhoto) {
        review = nil
        reviewChoices = []
        previous = nil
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
        VStack(spacing: 5) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(model.zoomChoices, id: \.self) { value in
                        let selected = abs(model.zoom - value) < 0.05
                        let quality = model.zoomQuality.quality(at: value)
                        Button { model.setZoom(value) } label: {
                            Text(ZoomFormatting.label(value))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(selected ? .black : .white)
                                .frame(minWidth: 40, minHeight: 40)
                                .background(selected ? .yellow : .white.opacity(0.14), in: Circle())
                                .overlay(alignment: .bottomTrailing) {
                                    if quality == .digital {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.orange)
                                            .background(.black, in: Circle())
                                    }
                                }
                        }
                        .accessibilityLabel("Zoom \(ZoomFormatting.label(value)), \(quality.title)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    if !model.zoomChoices.contains(where: { abs($0-model.zoom) < 0.05 }) {
                        Text(ZoomFormatting.label(model.zoom))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.yellow)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            let quality = model.zoomQuality.quality(at: model.zoom)
            Button { showZoomHelp = true } label: {
                Label(quality.title, systemImage: quality.symbol)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(quality == .digital ? Color.orange : Color.white.opacity(0.75))
            }
            .accessibilityHint("Explica cómo se estima la calidad del zoom")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom")
        .alert("Calidad del zoom", isPresented: $showZoomHelp) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text("Los puntos nativos y el límite de ampliación se estiman con el formato activo de la cámara. Un aumento digital puede perder detalle. La lente elegida y el procesamiento final dependen de la luz, la distancia y el dispositivo.")
        }
    }

    private func cameraPreview(_ frame: UIImage) -> some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / max(1, frame.size.width),
                            geo.size.height / max(1, frame.size.height))
            let size = CGSize(width: frame.size.width * scale, height: frame.size.height * scale)
            ZStack {
                Image(uiImage: frame).resizable().scaledToFit()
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
            .clipShape(RoundedRectangle(cornerRadius: 16))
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
                        model.focus(CGPoint(x: point.x/size.width, y: point.y/size.height))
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
