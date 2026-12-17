import SwiftUI
import PhotosUI
import Photos
import UIKit

struct EditorView: View {
    @State private var selection: PhotosPickerItem?
    @State private var original: Data?
    @State private var preview: UIImage?
    @State private var strength = 1.0
    @State private var showingOriginal = false
    @State private var busy = false
    @State private var message: String?
    @State private var showMessage = false
    @State private var revision = UUID()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 20).fill(Color.secondary.opacity(0.10))
                        if let preview {
                            if showingOriginal, let original, let image = UIImage(data: original) {
                                Image(uiImage: image).resizable().scaledToFit()
                            } else {
                                Image(uiImage: preview).resizable().scaledToFit()
                            }
                        } else {
                            ContentUnavailableView("Tu foto vintage", systemImage: "photo.on.rectangle",
                                description: Text("Selecciona una imagen de tu fototeca."))
                        }
                    }
                    .frame(height: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    PhotosPicker(selection: $selection, matching: .images) {
                        Label("Seleccionar foto", systemImage: "photo")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                    if original != nil {
                        Toggle("Ver original", isOn: $showingOriginal)
                        HStack {
                            Text("Intensidad")
                            Spacer()
                            Text("\(Int(strength * 100)) %").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: $strength, in: 0...1, step: 0.05) { editing in
                            if !editing { updatePreview() }
                        }
                        Button {
                            save()
                        } label: {
                            Label("Guardar copia en Fotos", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy)
                    }
                    if busy { ProgressView("Procesando…") }
                }
                .padding()
            }
            .navigationTitle("Vintage Cam")
            .onChange(of: selection) { _, item in
                guard let item else { return }
                load(item)
            }
            .alert("Vintage Cam", isPresented: $showMessage) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
        }
    }

    @MainActor private func notify(_ text: String) {
        message = text
        showMessage = true
    }

    @MainActor private func load(_ item: PhotosPickerItem) {
        let id = UUID()
        revision = id
        busy = true
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw PhotoFilter.Failure.decode }
                guard revision == id else { return }
                original = data
                preview = nil
                showingOriginal = false
                busy = false
                updatePreview()
            } catch {
                guard revision == id else { return }
                busy = false
                notify(error.localizedDescription)
            }
        }
    }

    @MainActor private func updatePreview() {
        guard let original else { return }
        let id = UUID()
        revision = id
        let amount = strength
        busy = true
        Task {
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try PhotoFilter.render(original, strength: amount, preview: true)
                }.value
                guard revision == id else { return }
                preview = UIImage(data: data)
                busy = false
            } catch {
                guard revision == id else { return }
                busy = false
                notify(error.localizedDescription)
            }
        }
    }

    @MainActor private func save() {
        guard let original else { return }
        let amount = strength
        busy = true
        Task {
            defer { busy = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                notify("Permite añadir fotos en Ajustes para guardar una copia.")
                return
            }
            do {
                let jpeg = try await Task.detached(priority: .userInitiated) {
                    try PhotoFilter.render(original, strength: amount, preview: false)
                }.value
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: jpeg, options: nil)
                }
                notify("Copia guardada en tu fototeca.")
            } catch {
                notify(error.localizedDescription)
            }
        }
    }
}
