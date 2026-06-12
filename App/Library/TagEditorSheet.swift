import SwiftUI
import SketchLibrary

struct TagEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let notebook: NotebookInfo
    let onDone: () async -> Void

    @State private var tags: [String] = []
    @State private var knownTags: [String] = []
    @State private var newTag = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Tags on \"\(notebook.title)\"") {
                    ForEach(tags, id: \.self) { tag in
                        Label(tag, systemImage: "tag.fill")
                    }
                    .onDelete { tags.remove(atOffsets: $0) }
                    HStack {
                        TextField("Add tag", text: $newTag)
                            .onSubmit(addTag)
                        Button("Add", action: addTag)
                            .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                let suggestions = knownTags.filter { !tags.contains($0) }
                if !suggestions.isEmpty {
                    Section("Existing tags") {
                        ForEach(suggestions, id: \.self) { tag in
                            Button { tags.append(tag) } label: {
                                Label(tag, systemImage: "plus")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Tags")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task {
                            try? await model.store.setTags(id: notebook.id, tags: tags)
                            await onDone()
                            await model.refreshSidebar()
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                tags = notebook.tags
                knownTags = (try? await model.store.allTags()) ?? []
            }
        }
    }

    func addTag() {
        let tag = newTag.trimmingCharacters(in: .whitespaces)
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        tags.append(tag)
        newTag = ""
    }
}
