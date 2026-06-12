import SwiftUI
import SketchLibrary

/// Flat folder picker: lists every folder (walked breadth-first) plus root.
struct MoveSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let itemName: String
    let onMove: (String) async -> Void

    @State private var allFolders: [FolderInfo] = []

    var body: some View {
        NavigationStack {
            List {
                Button {
                    Task { await onMove(""); dismiss() }
                } label: {
                    Label("Library (top level)", systemImage: "books.vertical")
                }
                ForEach(allFolders) { folder in
                    Button {
                        Task { await onMove(folder.path); dismiss() }
                    } label: {
                        Label(folder.path.replacingOccurrences(of: "/", with: " / "),
                              systemImage: "folder")
                    }
                }
            }
            .navigationTitle("Move \"\(itemName)\"")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                var result: [FolderInfo] = []
                var queue = (try? await model.store.folders(in: "")) ?? []
                while !queue.isEmpty {
                    let folder = queue.removeFirst()
                    result.append(folder)
                    queue.append(contentsOf: (try? await model.store.folders(in: folder.path)) ?? [])
                }
                allFolders = result.sorted { $0.path < $1.path }
            }
        }
    }
}
