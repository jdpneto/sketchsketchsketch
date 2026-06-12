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
                        TagRow(tag: tag)
                    }
                }
            }
        }
        .navigationTitle("Library")
        .toolbar {
            // Last-resort recovery action (spec §6)
            ToolbarItem(placement: .secondaryAction) {
                Button("Rebuild Library Index", systemImage: "arrow.clockwise") {
                    Task { await model.rebuildIndex() }
                }
            }
        }
    }
}

/// Sidebar row for a single tag with rename / delete context menu actions.
struct TagRow: View {
    @Environment(AppModel.self) private var model
    let tag: String
    @State private var showRename = false
    @State private var newName = ""
    @State private var confirmDelete = false

    var body: some View {
        Label(tag, systemImage: "tag")
            .tag(SidebarItem.tag(tag))
            .contextMenu {
                Button("Rename Tag", systemImage: "pencil") {
                    newName = tag
                    showRename = true
                }
                Button("Delete Tag", systemImage: "trash", role: .destructive) {
                    confirmDelete = true
                }
            }
            .alert("Rename Tag", isPresented: $showRename) {
                TextField("Name", text: $newName)
                Button("Rename") {
                    let trimmed = newName.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty, trimmed != tag else { return }
                    let wasSelected = model.selection == .tag(tag)
                    Task {
                        try? await model.store.renameTag(tag, to: trimmed)
                        await model.refreshSidebar()
                        if wasSelected { model.selection = .tag(trimmed) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete tag \"\(tag)\" from all notebooks?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Tag", role: .destructive) {
                    Task {
                        try? await model.store.deleteTag(tag)
                        await model.refreshSidebar()
                        if model.selection == .tag(tag) { model.selection = .folder("") }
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
