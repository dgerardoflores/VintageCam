import SwiftUI
import PhotosUI
import UIKit

enum CameraTool: String, CaseIterable, Identifiable {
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

struct CameraToolbar: View {
    @ObservedObject var model: CameraViewModel
    @Binding var toolsOpen: Bool
    @Binding var flash: CameraFlash
    @Binding var night: Bool
    let videoMode: Bool
    let videoBusy: Bool
    let burstEnabled: Bool
    let countdown: Int?
    let onClose: () -> Void

    var body: some View {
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
                onClose()
            } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Cerrar cámara")
        }
        .disabled(model.recording || videoBusy || countdown != nil)
    }

}

struct CameraToolsPanel: View {
    @ObservedObject var model: CameraViewModel
    @Binding var selectedTool: CameraTool
    @Binding var recipe: EditRecipe
    @Binding var flash: CameraFlash
    @Binding var night: Bool
    @Binding var timer: Int
    @Binding var bias: Double
    @Binding var gridEnabled: Bool
    @Binding var levelEnabled: Bool
    @Binding var burstEnabled: Bool
    let videoMode: Bool
    let onAssistant: () -> Void

    var body: some View {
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
                    Button { onAssistant() } label: {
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

}

struct CameraDock: View {
    @ObservedObject var model: CameraViewModel
    @Binding var videoMode: Bool
    @Binding var toolsOpen: Bool
    @Binding var librarySelection: PhotosPickerItem?
    let recentThumbnail: UIImage?
    let countdown: Int?
    let videoBusy: Bool
    let reviewing: Bool
    let onCapture: () -> Void
    let onCancelCountdown: () -> Void
    let onStartVideo: () -> Void
    let onStopVideo: () -> Void
    let onSwitchCamera: () -> Void

    var body: some View {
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
                        if model.recording { onStopVideo() }
                        else { onStartVideo() }
                    } else if countdown != nil { onCancelCountdown() }
                    else { onCapture() }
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
                    onSwitchCamera()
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

}
