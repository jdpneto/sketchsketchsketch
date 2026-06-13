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
    /// Fires when the user starts a stroke (P2-10: clears any armed shape snap).
    var onStrokeBegan: (() -> Void)?
    /// Fires synchronously when the user lifts the pencil at a stroke's end.
    var onStrokeEnded: (() -> Void)?
    /// Fires when the user pauses (holds) the pencil mid/late in a stroke (P2-10).
    /// The controller arms a shape snap that is applied when the stroke commits.
    var onHoldDetected: (() -> Void)?
    /// Fires when the page canvas scroll view's zoom scale changes (P2-08).
    /// The controller uses this to disable outer-collection scrolling while zoomed.
    var onZoomChanged: ((CGFloat) -> Void)?

    /// Detects the "hold stroke to snap" pause (P2-10). Disabled unless shape snap
    /// is on, so an idle recognizer never costs anything on a normal page.
    private let holdRecognizer = HoldGestureRecognizer()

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
        // Page-scoped zoom (P2-08): the canvas zooms its OWN ink crisply (PKCanvasView
        // is a UIScrollView), and `syncPaperToZoom()` keeps the paper background scaled
        // + offset to match, so paper and ink move as a single page unit.
        cv.minimumZoomScale = 1
        cv.maximumZoomScale = 4
        cv.bouncesZoom = true
        cv.drawingPolicy = .anyInput
        cv.delegate = self

        clipsToBounds = true
        addSubview(bg)
        addSubview(cv)

        // Hold-to-snap pause detector (P2-10). Added to the canvas so it sees the
        // drawing touches; off until shape snap is enabled.
        holdRecognizer.addTarget(self, action: #selector(handleHold(_:)))
        holdRecognizer.isEnabled = false
        cv.addGestureRecognizer(holdRecognizer)

        isAccessibilityElement = true
        accessibilityIdentifier = "pageCanvas"
    }

    @objc private func handleHold(_ recognizer: HoldGestureRecognizer) {
        // `.began` is delivered once, while the pencil is still down; the controller
        // arms the snap and applies it when the stroke ends.
        if recognizer.state == .began { onHoldDetected?() }
    }

    /// Enables/disables the hold-to-snap pause detector for this page (P2-10).
    func setHoldToSnapEnabled(_ enabled: Bool) {
        holdRecognizer.isEnabled = enabled
    }

    /// Pooled/recycled construction default (cells dequeue then `configure`).
    convenience init() {
        self.init(paper: PaperSpec(template: .blank, customRef: nil, size: .a4, orientation: .portrait))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.frame = bounds
        syncPaperToZoom()
    }

    /// Keeps the paper background aligned under the ink as the canvas zooms/pans.
    /// PKCanvasView zooms only its own ink, so we scale + offset the sibling paper to
    /// match: a content point `p` (in 1× page coordinates) appears in the canvas at
    /// `p * zoomScale - contentOffset`, so the paper is scaled by `zoomScale` and its
    /// origin placed at `-contentOffset`. At 1× this is exactly `bounds`.
    private func syncPaperToZoom() {
        let z = canvas.zoomScale
        let o = canvas.contentOffset
        let s = bounds.size
        guard s.width > 0, s.height > 0 else { return }
        background.bounds = CGRect(origin: .zero, size: s)
        background.transform = CGAffineTransform(scaleX: z, y: z)
        background.center = CGPoint(x: -o.x + s.width * z / 2,
                                    y: -o.y + s.height * z / 2)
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

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        onStrokeBegan?()
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        onStrokeEnded?()
    }

    // MARK: UIScrollViewDelegate — zoom reporting (P2-08)
    // PKCanvasViewDelegate inherits UIScrollViewDelegate; we implement scrollViewDidZoom
    // here (while the controller remains the PKCanvasViewDelegate owner) so the controller
    // can observe zoom changes via the onZoomChanged callback without stealing the delegate.

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        syncPaperToZoom()
        onZoomChanged?(scrollView.zoomScale)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // Panning a zoomed page: keep the paper aligned under the ink.
        syncPaperToZoom()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView,
                                 with view: UIView?, atScale scale: CGFloat) {
        syncPaperToZoom()
        onZoomChanged?(scale)
    }
}
