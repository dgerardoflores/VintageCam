import Foundation
import SwiftUI

struct PhotoProject: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var created = Date()
    var recipe: EditRecipe
}

/// Stores explicit project copies in private app storage. The Photos original is never modified.
actor PhotoProjectStore {
    static let shared = PhotoProjectStore()
    private var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VintageCamPhotoProjects", isDirectory: true)
    }
    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func write(_ project: PhotoProject) throws {
        try JSONEncoder().encode(project).write(to: folder(project.id).appendingPathComponent("project.json"), options: .atomic)
    }
    func save(_ data: Data, recipe: EditRecipe) throws {
        let project = PhotoProject(name: "Foto " + Date().formatted(date: .abbreviated, time: .shortened), recipe: recipe)
        let fm = FileManager.default
        try fm.createDirectory(at: folder(project.id), withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        do {
            try data.write(to: folder(project.id).appendingPathComponent("original.image"), options: .atomic)
            try write(project)
        } catch {
            try? fm.removeItem(at: folder(project.id))
            throw error
        }
    }
    func list() -> [PhotoProject] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")) else { return nil }
            return try? JSONDecoder().decode(PhotoProject.self, from: data)
        }.sorted { $0.created > $1.created }
    }
    func open(_ id: UUID) throws -> (Data, EditRecipe) {
        let project = try JSONDecoder().decode(PhotoProject.self, from: Data(contentsOf: folder(id).appendingPathComponent("project.json")))
        return (try Data(contentsOf: folder(id).appendingPathComponent("original.image")), project.recipe)
    }
    func rename(_ id: UUID, name: String) throws {
        var project = try JSONDecoder().decode(PhotoProject.self, from: Data(contentsOf: folder(id).appendingPathComponent("project.json")))
        project.name = String(name.prefix(80))
        try write(project)
    }
    func delete(_ id: UUID) throws { try FileManager.default.removeItem(at: folder(id)) }
}

struct PhotoLibraryProjectsView: View {
    @Environment(\.dismiss) private var dismiss
    let onOpen: (Data, EditRecipe) -> Void
    @State private var projects: [PhotoProject] = []
    @State private var renaming: PhotoProject?
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if projects.isEmpty { Text("Guarda un proyecto desde el menú de una foto editada.").foregroundStyle(.secondary) }
                ForEach(projects) { project in
                    Button {
                        Task {
                            do {
                                let (data, recipe) = try await PhotoProjectStore.shared.open(project.id)
                                onOpen(data, recipe)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(project.name)
                            Text(project.created.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }.contextMenu {
                        Button("Renombrar") { name = project.name; renaming = project }
                        Button("Eliminar", role: .destructive) { remove(project.id) }
                    }
                }
            }
            .navigationTitle("Proyectos de fotos")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } }
            .task { projects = await PhotoProjectStore.shared.list() }
            .alert("Renombrar proyecto", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Nombre", text: $name)
                Button("Guardar") {
                    guard let project = renaming, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    let value = name
                    Task {
                        do {
                            try await PhotoProjectStore.shared.rename(project.id, name: value)
                            projects = await PhotoProjectStore.shared.list()
                        } catch { self.error = error.localizedDescription }
                    }
                }
                Button("Cancelar", role: .cancel) { renaming = nil }
            }
            .alert("Proyecto", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Aceptar", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    private func remove(_ id: UUID) {
        Task {
            do {
                try await PhotoProjectStore.shared.delete(id)
                projects = await PhotoProjectStore.shared.list()
            } catch { self.error = error.localizedDescription }
        }
    }
}
