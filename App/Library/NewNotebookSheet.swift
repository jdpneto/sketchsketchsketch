import SwiftUI
import SketchLibrary
import SketchbookFormat
import UniformTypeIdentifiers

struct NewNotebookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderPath: String
    let onCreate: () async -> Void

    @State private var title = ""
    @State private var cover = "red"
    @State private var template: PaperTemplate = .ruled
    @State private var size: PageSize = .a4
    @State private var orientation: PageOrientation = .portrait
    @State private var customTemplates: [TemplateInfo] = []
    @State private var selectedCustom: TemplateInfo?
    @State private var showImporter = false
    @State private var creationFailed = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") {
                    TextField("Notebook title", text: $title)
                        .accessibilityIdentifier("notebookTitleField")
                }
                Section("Cover") {
                    HStack(spacing: 12) {
                        ForEach(coverPalette.keys.sorted(), id: \.self) { key in
                            Circle()
                                .fill(coverPalette[key]!)
                                .frame(width: 36, height: 36)
                                .overlay {
                                    if cover == key {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.white)
                                    }
                                }
                                .onTapGesture { cover = key }
                                .accessibilityLabel("\(key) cover")
                                .accessibilityAddTraits(cover == key ? [.isSelected] : [])
                        }
                    }
                }
                Section("Paper") {
                    Picker("Template", selection: $template) {
                        Text("Blank").tag(PaperTemplate.blank)
                        Text("Ruled").tag(PaperTemplate.ruled)
                        Text("Grid").tag(PaperTemplate.grid)
                        Text("Dotted").tag(PaperTemplate.dotted)
                        Text("Custom").tag(PaperTemplate.custom)
                    }
                    if template == .custom {
                        Picker("Custom paper", selection: $selectedCustom) {
                            Text("Choose…").tag(nil as TemplateInfo?)
                            ForEach(customTemplates) { t in
                                Text(t.name).tag(t as TemplateInfo?)
                            }
                        }
                        Button("Import image or PDF…") { showImporter = true }
                    }
                    Picker("Size", selection: $size) {
                        Text("A4").tag(PageSize.a4)
                        Text("US Letter").tag(PageSize.letter)
                    }
                    Picker("Orientation", selection: $orientation) {
                        Text("Portrait").tag(PageOrientation.portrait)
                        Text("Landscape").tag(PageOrientation.landscape)
                    }
                    PaperCanvasView(paper: PaperSpec(template: template == .custom ? .blank : template,
                                                     size: size, orientation: orientation))
                        .frame(height: 160)
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("New Notebook")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { Task { await create() } }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty
                                  || (template == .custom && selectedCustom == nil))
                        .accessibilityIdentifier("createNotebookButton")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.image, .pdf]) { result in
                guard case .success(let url) = result else { return }
                Task {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    let name = url.deletingPathExtension().lastPathComponent
                    if let imported = try? await model.store.importTemplate(from: url, named: name) {
                        customTemplates = (try? await model.store.templates()) ?? []
                        selectedCustom = imported
                    }
                }
            }
            .task { customTemplates = (try? await model.store.templates()) ?? [] }
            .alert("Couldn't create notebook", isPresented: $creationFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Something went wrong while creating the notebook. Please try again.")
            }
        }
    }

    func create() async {
        let paper = PaperSpec(template: template, size: size, orientation: orientation)
        do {
            _ = try await model.store.createNotebook(titled: title, in: folderPath, paper: paper,
                                                     cover: cover,
                                                     customTemplate: template == .custom ? selectedCustom?.id : nil)
            await onCreate()
            dismiss()
        } catch {
            creationFailed = true
        }
    }
}
