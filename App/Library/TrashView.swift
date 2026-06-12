import SwiftUI
import SketchLibrary

struct TrashView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [TrashItem] = []

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableView("Trash is empty", systemImage: "trash")
            }
            ForEach(items) { item in
                HStack {
                    Image(systemName: item.kind == .folder ? "folder" : "book.closed")
                    VStack(alignment: .leading) {
                        Text(item.displayName)
                        Text("Deleted \(item.trashedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Restore") {
                        Task {
                            try? await model.store.restore(trashID: item.id)
                            await reload()
                            await model.refreshSidebar()
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .swipeActions {
                    Button("Delete Now", role: .destructive) {
                        Task {
                            try? await model.store.deletePermanently(trashID: item.id)
                            await reload()
                        }
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
        .navigationTitle("Trash")
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Text("Items are deleted permanently after 30 days")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task { await reload() }
    }

    @MainActor
    func reload() async {
        items = (try? await model.store.trashItems()) ?? []
    }
}
