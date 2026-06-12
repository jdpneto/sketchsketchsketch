import SwiftUI
import SketchLibrary

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            switch model.selection {
            case .folder(let path):
                FolderContentView(folderPath: path)
            case .recents:
                FolderContentView(mode: .recents)
            case .favorites:
                FolderContentView(mode: .favorites)
            case .tag(let tag):
                FolderContentView(mode: .tag(tag))
            case .trash:
                TrashView()
            case nil:
                ContentUnavailableView("Select a folder", systemImage: "folder")
            }
        }
        .task { await model.start() }
        .alert("Some notebooks need repair",
               isPresented: Binding(
                   get: { !model.damaged.isEmpty },
                   set: { if !$0 { model.damaged = [] } }
               )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(model.damaged.count) notebook(s) could not be read. They remain on disk untouched.")
        }
    }
}

// TEMPORARY STUBS — Task 14 replaces FolderContentView; Task 16 replaces TrashView.
struct FolderContentView: View {
    enum Mode: Equatable { case folder, recents, favorites, tag(String) }
    var folderPath: String = ""
    var mode: Mode = .folder
    var body: some View { Text("Content: \(folderPath)") }
}

struct TrashView: View {
    var body: some View { Text("Trash") }
}
