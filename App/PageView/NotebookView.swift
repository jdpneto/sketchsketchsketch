import SwiftUI
import SketchLibrary
import SketchbookFormat

/// The real page view (P2-01..P2-13): opens a `SketchbookDocument` over the
/// notebook package, builds a `NotebookViewController`, and composes the toolbar
/// + add-page chrome around it. Replaces Phase 1's read-only `PagePlaceholderView`.
struct NotebookView: View {
    @Environment(AppModel.self) private var model
    let notebookID: UUID

    @State private var vc: NotebookViewController?
    @State private var tools: ToolController?
    @State private var pencilOnly = false
    @State private var canUndo = false
    @State private var canRedo = false
    @State private var showColorPalette = false
    @State private var loadError = false

    var body: some View {
        Group {
            if let vc, let tools {
                NotebookHostView(controller: vc)
                    .ignoresSafeArea()
                    .safeAreaInset(edge: .top) {
                        ToolbarView(tools: tools, canUndo: canUndo, canRedo: canRedo,
                                    onUndo: { vc.performUndo() }, onRedo: { vc.performRedo() },
                                    pencilOnly: $pencilOnly, showColorPalette: $showColorPalette)
                    }
                    .onChange(of: pencilOnly) { _, on in vc.setPencilOnly(on) }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { vc.addPageAtEnd() } label: { Image(systemName: "plus.square.on.square") }
                                .accessibilityIdentifier("addPageButton")
                                .accessibilityLabel("Add Page")
                        }
                    }
            } else if loadError {
                ContentUnavailableView("Can't open this notebook", systemImage: "exclamationmark.triangle",
                                       description: Text("The notebook may be damaged or was created by a newer version of the app."))
            } else { ProgressView() }
        }
        .task { await load() }
    }

    @MainActor private func load() async {
        do {
            let opened = try await model.store.openNotebook(id: notebookID)
            let doc = SketchbookDocument(fileURL: opened.packageURL, manifest: opened.manifest)
            // Bridge UIDocument's completion-handler `open` rather than the auto-
            // generated async `open()`: the latter is `nonisolated`, so it would
            // send the `@MainActor` (non-Sendable) document across an actor hop,
            // which Swift 6 `complete` concurrency rejects. The override runs its
            // completion on the main actor (`MainActor.assumeIsolated`), so this
            // continuation resumes on the main actor with `self`/`doc` intact.
            let didOpen: Bool = await withCheckedContinuation { continuation in
                doc.open { success in continuation.resume(returning: success) }
            }
            guard didOpen else { loadError = true; return }
            let tc = ToolController(settingsURL: model.toolSettingsURL)
            let controller = NotebookViewController(document: doc, tools: tc)
            controller.onUndoStateChanged = { u, r in canUndo = u; canRedo = r }
            controller.onShowColorPalette = { showColorPalette = true }
            self.tools = tc
            self.vc = controller
            try? await model.store.markOpened(id: notebookID)
        } catch { loadError = true }
    }
}

/// Thin `UIViewControllerRepresentable` over `NotebookViewController`. Kept
/// separate from `NotebookView` so the async open lives in SwiftUI `.task` and
/// the representable only ever receives an already-built controller.
struct NotebookHostView: UIViewControllerRepresentable {
    let controller: NotebookViewController

    func makeUIViewController(context: Context) -> NotebookViewController { controller }

    func updateUIViewController(_ controller: NotebookViewController, context: Context) {
        // The controller is owned by SwiftUI @State for the lifetime of the view;
        // nothing to push on update.
    }

    /// Reliable teardown for the representable. SwiftUI calls this when the hosted
    /// controller is permanently removed — including a `NavigationStack` pop (Back),
    /// which does NOT trigger `viewDidDisappear`'s `isMovingFromParent` /
    /// `isBeingDismissed` guard. Flushing + closing here guarantees the document is
    /// released so the SAME notebook can be reopened in-session (P2-13 / X-10).
    /// `flushAndClose()` is idempotent, so closing here and (when applicable) in
    /// `viewDidDisappear` is safe.
    static func dismantleUIViewController(_ controller: NotebookViewController,
                                          coordinator: Void) {
        controller.flushAndClose()
    }
}
