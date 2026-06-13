import UIKit
import PencilKit
import SketchbookFormat

/// A `PKCanvasView` whose `undoManager` can be redirected to a shared,
/// notebook-level `UndoManager` so interactive strokes across every page feed
/// one deep undo history (P2-09). When no shared manager is set it falls back to
/// the responder chain's manager (default PencilKit behavior).
@MainActor
final class SharedUndoCanvasView: PKCanvasView {
    var sharedUndoManager: UndoManager?
    override var undoManager: UndoManager? { sharedUndoManager ?? super.undoManager }
}

/// One editable page: a transparent `PKCanvasView` over a `PaperBackgroundView`.
/// The paper renders the template (P2-12); the canvas holds the ink. Drawing
/// changes are reported on every change (the Task 30 coordinator debounces) so
/// the document can autosave that page, and stroke-end is reported for
/// hold-to-snap shape detection (P2-10).
@MainActor
final class PageCanvasView: UIView {
    let canvas: PKCanvasView
    private let background: PaperBackgroundView
    private let typedCanvas: SharedUndoCanvasView

    /// Fires on every change; debounced by the autosave coordinator (Task 30).
    var onDrawingChanged: ((Data) -> Void)?
    /// Fires synchronously when the user lifts the pencil at a stroke's end.
    var onStrokeEnded: (() -> Void)?
    /// Fires when the page canvas scroll view's zoom scale changes (P2-08).
    /// The controller uses this to disable outer-collection scrolling while zoomed.
    var onZoomChanged: ((CGFloat) -> Void)?

    init(paper: PaperSpec) {
        let bg = PaperBackgroundView(paper: paper)
        let cv = SharedUndoCanvasView(frame: CGRect(origin: .zero, size: paper.renderSize))
        self.background = bg
        self.typedCanvas = cv
        self.canvas = cv
        super.init(frame: CGRect(origin: .zero, size: paper.renderSize))

        // X-06: keep user-chosen ink colors exact. PencilKit only auto-darkens
        // ink when the canvas's interface style is dark; pin the (transparent)
        // canvas to light so picked colors render as-is. The paper background
        // view still adapts to dark mode independently.
        cv.overrideUserInterfaceStyle = .light
        cv.backgroundColor = .clear
        cv.isOpaque = false
        // Page zoom is temporarily disabled: PKCanvasView's internal zoom scales only
        // the ink, not the sibling paper background, so the two desync. Proper
        // page-scoped zoom (paper + ink as one unit) needs a rework, so for now keep
        // the page at 1× rather than ship the broken behavior.
        cv.minimumZoomScale = 1
        cv.maximumZoomScale = 1
        cv.drawingPolicy = .anyInput
        cv.delegate = self

        addSubview(bg)
        addSubview(cv)

        isAccessibilityElement = true
        accessibilityIdentifier = "pageCanvas"
    }

    /// Pooled/recycled construction default (cells dequeue then `configure`).
    convenience init() {
        self.init(paper: PaperSpec(template: .blank, customRef: nil, size: .a4, orientation: .portrait))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        background.frame = bounds
        canvas.frame = bounds
    }

    /// Sets the paper template, custom image, and initial ink for this page.
    /// A corrupt `.drawing` leaves the page blank-but-editable (Spec §12) without
    /// throwing — the bytes are preserved on disk because we never write back what
    /// we failed to read.
    func configure(paper: PaperSpec, customImage: UIImage?, drawingData: Data) {
        background.paper = paper
        background.customImage = customImage
        canvas.drawing = (try? PKDrawing(data: drawingData)) ?? PKDrawing()
        // Reset any residual magnification from a previous page this pooled canvas
        // rendered. A canvas left at zoomScale > 1 has contentSize > bounds, so a
        // pencil drag scrolls instead of draws (Bug 6).
        if canvas.zoomScale != 1 { canvas.setZoomScale(1, animated: false) }
        publishInkAccessibility()
    }

    func apply(tool: PKTool) {
        canvas.tool = tool
    }

    func setDrawingPolicy(_ policy: PKCanvasViewDrawingPolicy) {
        canvas.drawingPolicy = policy
    }

    /// Redirect this page's undo registrations to the shared notebook manager.
    func setSharedUndoManager(_ manager: UndoManager) {
        typedCanvas.sharedUndoManager = manager
    }

    /// Re-skins the paper behind the ink without touching the drawing (P2-12).
    func updatePaper(_ paper: PaperSpec, customImage: UIImage?) {
        background.paper = paper
        background.customImage = customImage
    }

    /// Reflects whether the page currently holds ink, for UI tests / VoiceOver.
    func publishInkAccessibility() {
        accessibilityValue = canvas.drawing.bounds.isEmpty ? "empty" : "hasInk"
    }
}

extension PageCanvasView: PKCanvasViewDelegate {
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        onDrawingChanged?(canvas.drawing.dataRepresentation())
        publishInkAccessibility()
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        onStrokeEnded?()
    }

    // MARK: UIScrollViewDelegate — zoom reporting (P2-08)
    // PKCanvasViewDelegate inherits UIScrollViewDelegate; we implement scrollViewDidZoom
    // here (while the controller remains the PKCanvasViewDelegate owner) so the controller
    // can observe zoom changes via the onZoomChanged callback without stealing the delegate.

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        onZoomChanged?(scrollView.zoomScale)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView,
                                 with view: UIView?, atScale scale: CGFloat) {
        onZoomChanged?(scale)
    }
}
