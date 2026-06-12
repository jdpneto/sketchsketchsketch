import SwiftUI
import SketchLibrary

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section {
                Label("All Notebooks", systemImage: "books.vertical")
                    .tag(SidebarItem.folder(""))
                Label("Recents", systemImage: "clock").tag(SidebarItem.recents)
                Label("Favorites", systemImage: "star").tag(SidebarItem.favorites)
                Label("Trash", systemImage: "trash").tag(SidebarItem.trash)
            }
            Section("Folders") {
                ForEach(model.rootFolders) { folder in
                    FolderTreeRow(folder: folder)
                }
            }
            if !model.allTags.isEmpty {
                Section("Tags") {
                    ForEach(model.allTags, id: \.self) { tag in
                        Label(tag, systemImage: "tag").tag(SidebarItem.tag(tag))
                    }
                }
            }
        }
        .navigationTitle("Library")
        .toolbar {
            // Last-resort recovery action (spec §6)
            ToolbarItem(placement: .secondaryAction) {
                Button("Rebuild Library Index", systemImage: "arrow.clockwise") {
                    Task {
                        try? await model.store.rebuildIndex()
                        await model.refreshSidebar()
                    }
                }
            }
        }
    }
}

/// One sidebar folder row that lazily discloses its subfolders.
struct FolderTreeRow: View {
    @Environment(AppModel.self) private var model
    let folder: FolderInfo
    @State private var children: [FolderInfo] = []
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(children) { child in
                FolderTreeRow(folder: child)
            }
        } label: {
            Label(folder.name, systemImage: "folder").tag(SidebarItem.folder(folder.path))
        }
        .task(id: expanded) {
            if expanded { children = (try? await model.store.folders(in: folder.path)) ?? [] }
        }
    }
}
