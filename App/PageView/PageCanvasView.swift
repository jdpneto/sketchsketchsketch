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

    /// Detects the "hold stroke to snap" pause (P2-10). Disabled unless shape snap
    /// is on, so an idle recognizer never costs anything on a normal page.
    private let holdRecognizer = HoldGestureRecognizer()

    /// A plain container that carries the global-zoom display transform. The canvas
    /// lives INSIDE it at a fixed frame, so the `PKCanvasView` (a scroll view) is never
    /// itself transformed or hand-resized — transforming the scroll view directly left
    /// it in a state where drawing was blocked until a re-layout (a zoom) kicked it.
    private let zoomContainer = UIView()

    /// The page's display size at global zoom 1× (the ink coordinate space). Ink is
    /// stored here so it stays put across zoom; the global zoom is applied as a display
    /// transform, not a change to the stored coordinates. Set by the controller.
    var pageBaseSize: CGSize = .zero {
        didSet { if pageBaseSize != oldValue { setNeedsLayout() } }
    }
    /// The current notebook-wide zoom factor. Set by the controller on every live page
    /// when the user pinches; the canvas + paper are scaled by it for display.
    var pageZoom: CGFloat = 1 {
        didSet { if pageZoom != oldValue { setNeedsLayout() } }
    }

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
        cv.drawingPolicy = .anyInput
        cv.delegate = self
        // Global zoom (P2-08): zoom is a notebook-wide factor that scales every page
        // CELL together (driven by a pinch on the collection), NOT per-page. So this
        // canvas never scrolls or zooms itself; it is displayed at the global zoom via a
        // scale transform applied in `layoutSubviews`.
        cv.minimumZoomScale = 1
        cv.maximumZoomScale = 1
        // ONE finger/pencil must ALWAYS draw, never scroll. We DISABLE the canvas's pan
        // recognizer but keep it a scroll view (`isScrollEnabled` stays true): that makes
        // PencilKit's drawing gesture own single touches and makes the parent collection
        // DEFER to it, so a Pencil drag inks. Turning `isScrollEnabled` fully off instead
        // let the collection capture the Pencil and scroll the page — the reported bug.
        // With the pan disabled, two-finger gestures fall through to the collection
        // (pinch = zoom, drag = scroll between pages); one finger in the side gutter (not
        // this canvas) scrolls the collection too.
        cv.panGestureRecognizer.isEnabled = false

        clipsToBounds = true
        // Paper is a direct subview filling the cell (drawn procedurally → re-renders
        // crisply at any zoom). The canvas goes inside the zoom container, which carries
        // the scale transform; the canvas itself is never transformed.
        addSubview(bg)
        zoomContainer.addSubview(cv)
        addSubview(zoomContainer)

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
        // The cell (this view's bounds) is `pageBaseSize * pageZoom`. The paper fills the
        // cell directly and re-renders crisply at any size. The canvas keeps a FIXED
        // frame of `pageBaseSize` (the ink coordinate space) inside the zoom container;
        // the CONTAINER carries the scale transform. So stored ink never moves when the
        // zoom changes, one base coordinate system holds at every zoom, and the scroll
        // view is never itself transformed (which is what blocked drawing).
        background.frame = bounds
        let base = pageBaseSize == .zero ? bounds.size : pageBaseSize
        zoomContainer.transform = .identity
        zoomContainer.bounds = CGRect(origin: .zero, size: base)
        zoomContainer.transform = CGAffineTransform(scaleX: pageZoom, y: pageZoom)
        zoomContainer.center = CGPoint(x: bounds.midX, y: bounds.midY)
        canvas.frame = CGRect(origin: .zero, size: base)
    }

    /// Sets the paper template, custom image, and initial ink for this page.
    /// A corrupt `.drawing` leaves the page blank-but-editable (Spec §12) without
    /// throwing — the bytes are preserved on disk because we never write back what
    /// we failed to read.
    func configure(paper: PaperSpec, customImage: UIImage?, drawingData: Data) {
        background.paper = paper
        background.customImage = customImage
        canvas.drawing = (try? PKDrawing(data: drawingData)) ?? PKDrawing()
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
}
