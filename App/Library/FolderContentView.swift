import SwiftUI
import SketchLibrary
import SketchbookFormat

struct FolderContentView: View {
    enum Mode: Equatable { case folder, recents, favorites, tag(String) }

    @Environment(AppModel.self) private var model
    var folderPath: String = ""
    var mode: Mode = .folder

    @State private var folders: [FolderInfo] = []
    @State private var notebooks: [NotebookInfo] = []
    @State private var searchText = ""
    @State private var showNewNotebook = false
    @State private var newFolderName = ""
    @State private var showNewFolder = false
    @State private var folderActionFailed = false

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 20)]

    var title: String {
        switch mode {
        case .folder: folderPath.isEmpty ? "All Notebooks"
                                         : (folderPath as NSString).lastPathComponent
        case .recents: "Recents"
        case .favorites: "Favorites"
        case .tag(let tag): "#\(tag)"
        }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(folders) { folder in
                    FolderCell(folder: folder)
                        .onTapGesture { model.selection = .folder(folder.path) }
                        .itemContextMenu(folder: folder, reload: reload)
                        .dropDestination(for: String.self) { ids, _ in
                            Task { await drop(ids: ids, into: folder.path) }
                            return true
                        }
                }
                ForEach(notebooks) { notebook in
                    NavigationLink(value: notebook) {
                        NotebookCell(notebook: notebook)
                    }
                    .buttonStyle(.plain)
                    .draggable(notebook.id.uuidString)
                    .itemContextMenu(notebook: notebook, reload: reload)
                }
            }
            .padding(20)
        }
        .navigationTitle(title)
        .navigationDestination(for: NotebookInfo.self) { notebook in
            PagePlaceholderView(notebookID: notebook.id)
        }
        .searchable(text: $searchText, prompt: "Titles and tags")
        .toolbar {
            if mode == .folder {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("New Notebook", systemImage: "book.closed") {
                            showNewNotebook = true
                        }
                        Button("New Folder", systemImage: "folder.badge.plus") {
                            showNewFolder = true
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .accessibilityIdentifier("addMenu")
                }
            }
        }
        .sheet(isPresented: $showNewNotebook) {
            NewNotebookSheet(folderPath: folderPath) { await reload() }
        }
        .alert("New Folder", isPresented: $showNewFolder) {
            TextField("Name", text: $newFolderName)
            Button("Create") {
                let name = newFolderName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                Task {
                    do {
                        _ = try await model.store.createFolder(named: name, in: folderPath)
                        newFolderName = ""
                        await reload()
                        await model.refreshSidebar()
                    } catch {
                        newFolderName = ""
                        await reload()
                        await model.refreshSidebar()
                        folderActionFailed = true
                    }
                }
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        }
        .alert("Couldn't create the folder", isPresented: $folderActionFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This location is no longer available. The library has been refreshed.")
        }
        .task(id: TaskKey(mode: mode, folderPath: folderPath, search: searchText)) {
            await reload()
        }
    }

    private struct TaskKey: Equatable {
        let mode: Mode
        let folderPath: String
        let search: String
    }

    @MainActor
    func reload() async {
        if !searchText.isEmpty {
            let results = (try? await model.store.search(searchText))
                ?? SearchResults(folders: [], notebooks: [])
            folders = results.folders
            notebooks = results.notebooks
            return
        }
        switch mode {
        case .folder:
            folders = (try? await model.store.folders(in: folderPath)) ?? []
            notebooks = (try? await model.store.notebooks(in: folderPath)) ?? []
        case .recents:
            folders = []
            notebooks = (try? await model.store.recents(limit: 30)) ?? []
        case .favorites:
            let favs = (try? await model.store.favorites()) ?? (folders: [], notebooks: [])
            folders = favs.folders
            notebooks = favs.notebooks
        case .tag(let tag):
            folders = []
            notebooks = (try? await model.store.notebooks(tagged: tag)) ?? []
        }
    }

    func drop(ids: [String], into destination: String) async {
        for idString in ids {
            guard let id = UUID(uuidString: idString) else { continue }
            try? await model.store.moveNotebook(id: id, toFolder: destination)
        }
        await reload()
        await model.refreshSidebar()
    }
}

