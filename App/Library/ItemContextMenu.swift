import SwiftUI
import SketchLibrary

struct NotebookContextMenu: ViewModifier {
    @Environment(AppModel.self) private var model
    let notebook: NotebookInfo
    let reload: () async -> Void

    @State private var showRename = false
    @State private var newTitle = ""
    @State private var showMove = false
    @State private var showTags = false
    @State private var confirmDelete = false
    @State private var actionFailed = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("Rename", systemImage: "pencil") {
                    newTitle = notebook.title
                    showRename = true
                }
                Button("Move…", systemImage: "folder") { showMove = true }
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    Task {
                        _ = try? await model.store.duplicateNotebook(id: notebook.id)
                        await reload()
                        await model.refreshSidebar()
                    }
                }
                Button(notebook.favorite ? "Unfavorite" : "Favorite",
                       systemImage: notebook.favorite ? "star.slash" : "star") {
                    Task {
                        try? await model.store.setNotebookFavorite(id: notebook.id, !notebook.favorite)
                        await reload()
                        await model.refreshSidebar()
                    }
                }
                Button("Tags…", systemImage: "tag") { showTags = true }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    confirmDelete = true
                }
            }
            .alert("Rename Notebook", isPresented: $showRename) {
                TextField("Title", text: $newTitle)
                Button("Rename") {
                    Task {
                        let trimmed = newTitle.trimmingCharacters(in: .whitespaces)
                        guard !trimmed.isEmpty, trimmed != notebook.title else { return }
                        try? await model.store.renameNotebook(id: notebook.id, to: trimmed)
                        await reload()
                        await model.refreshSidebar()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Move \"\(notebook.title)\" to Trash?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Move to Trash", role: .destructive) {
                    Task {
                        try? await model.store.trashNotebook(id: notebook.id)
                        await reload()
                        await model.refreshSidebar()
                    }
                }
            }
            .sheet(isPresented: $showMove) {
                MoveSheet(itemName: notebook.title) { destination in
                    do {
                        try await model.store.moveNotebook(id: notebook.id, toFolder: destination)
                    } catch {
                        actionFailed = true
                    }
                    await reload()
                    await model.refreshSidebar()
                }
            }
            .alert("Couldn't complete the action", isPresented: $actionFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The item or destination is no longer available. The library has been refreshed.")
            }
            .sheet(isPresented: $showTags) {
                TagEditorSheet(notebook: notebook) { await reload() }
            }
    }
}

struct FolderContextMenu: ViewModifier {
    @Environment(AppModel.self) private var model
    let folder: FolderInfo
    let reload: () async -> Void

    @State private var showRename = false
    @State private var newName = ""
    @State private var showMove = false
    @State private var confirmDelete = false
    @State private var actionFailed = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("Rename", systemImage: "pencil") {
                    newName = folder.name
                    showRename = true
                }
                Button("Move…", systemImage: "folder") { showMove = true }
                Button(folder.favorite ? "Unfavorite" : "Favorite",
                       systemImage: folder.favorite ? "star.slash" : "star") {
                    Task {
                        try? await model.store.setFolderFavorite(path: folder.path, !folder.favorite)
                        await reload()
                        await model.refreshSidebar()
                    }
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    confirmDelete = true
                }
            }
            .alert("Rename Folder", isPresented: $showRename) {
                TextField("Name", text: $newName)
                Button("Rename") {
                    Task {
                        let trimmed = newName.trimmingCharacters(in: .whitespaces)
                        guard !trimmed.isEmpty, trimmed != folder.name else { return }
                        if let newPath = try? await model.store.renameFolder(path: folder.path, to: trimmed) {
                            if model.selection == .folder(folder.path) {
                                model.selection = .folder(newPath)
                            }
                        }
                        await reload()
                        await model.refreshSidebar()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Move \"\(folder.name)\" and everything inside to Trash?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Move to Trash", role: .destructive) {
                    Task {
                        try? await model.store.trashFolder(path: folder.path)
                        await reload()
                        await model.refreshSidebar()
                    }
                }
            }
            .sheet(isPresented: $showMove) {
                MoveSheet(itemName: folder.name) { destination in
                    do {
                        try await model.store.moveFolder(path: folder.path, toFolder: destination)
                    } catch {
                        actionFailed = true
                    }
                    await reload()
                    await model.refreshSidebar()
                }
            }
            .alert("Couldn't complete the action", isPresented: $actionFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The item or destination is no longer available. The library has been refreshed.")
            }
    }
}

extension View {
    func itemContextMenu(notebook: NotebookInfo, reload: @escaping () async -> Void) -> some View {
        modifier(NotebookContextMenu(notebook: notebook, reload: reload))
    }
    func itemContextMenu(folder: FolderInfo, reload: @escaping () async -> Void) -> some View {
        modifier(FolderContextMenu(folder: folder, reload: reload))
    }
}
