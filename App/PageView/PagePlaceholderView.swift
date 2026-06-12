import SwiftUI
import PDFKit
import SketchLibrary
import SketchbookFormat

/// Read-only page view: renders the notebook's paper template (P1-14).
/// Phase 2 replaces this with the PencilKit canvas.
struct PagePlaceholderView: View {
    @Environment(AppModel.self) private var model
    let notebookID: UUID

    @State private var manifest: NotebookManifest?
    @State private var customImage: UIImage?
    @State private var loadError = false

    var body: some View {
        Group {
            if let manifest {
                ScrollView([.horizontal, .vertical]) {
                    PaperCanvasView(paper: manifest.paper, customImage: customImage)
                        .frame(width: manifest.paper.renderSize.width,
                               height: manifest.paper.renderSize.height)
                        .shadow(radius: 4)
                        .padding(40)
                }
                .navigationTitle(manifest.title)
                .navigationBarTitleDisplayMode(.inline)
            } else if loadError {
                ContentUnavailableView("Can't open this notebook",
                                       systemImage: "exclamationmark.triangle",
                                       description: Text("The notebook may be damaged or was created by a newer version of the app."))
            } else {
                ProgressView()
            }
        }
        .task { await load() }
    }

    @MainActor
    func load() async {
        do {
            let loaded = try await model.store.openNotebook(id: notebookID)
            manifest = loaded.manifest
            if loaded.manifest.paper.template == .custom,
               let ref = loaded.manifest.paper.customRef {
                let fileURL = loaded.packageURL.appendingPathComponent(ref)
                if fileURL.pathExtension.lowercased() == "pdf" {
                    if let doc = PDFDocument(url: fileURL), let page = doc.page(at: 0) {
                        customImage = page.thumbnail(of: loaded.manifest.paper.renderSize,
                                                     for: .mediaBox)
                    }
                } else {
                    customImage = UIImage(contentsOfFile: fileURL.path)
                }
            }
            try? await model.store.markOpened(id: notebookID)
        } catch {
            loadError = true
        }
    }
}
