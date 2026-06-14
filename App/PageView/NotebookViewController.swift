import UIKit
import PencilKit
import PDFKit
import Combine
import SketchbookFormat
import SketchCanvas
import SketchLibrary

/// Virtualized vertical notebook: one collection-view row per page. Visible pages
/// are live `PageCanvasView`s (drawing loaded lazily); off-screen pages are cached
/// raster previews. Hosts the notebook-level undo manager (wired in Task 25) and,
/// later, the thumbnail navigator / page ops (Tasks 23–25).
@MainActor
final class NotebookViewController: UIViewController {
    let document: SketchbookDocument
    let tools: ToolController

    /// Notebook-level undo manager shared by every page canvas (spec §7). Page
    /// canvases override their own `undoManager` to return this one (Task 25).
    let notebookUndoManager = UndoManager()
    override var undoManager: UndoManager? { notebookUndoManager }
    override var canBecomeFirstResponder: Bool { true }

    /// Hold-to-snap shape assistance shared across every live page (P2-10).
    private let shapeSnap = ShapeSnapController()
    /// The live page whose in-progress stroke is armed to snap (a hold was detected).
    private weak var snapArmedPage: PageCanvasView?
    /// A page whose held stroke is waiting to snap once it COMMITS (P2-10). Snapping is
    /// driven by the commit (`drawingDidChange`), not the lift, so it never races
    /// PencilKit's stroke commit.
    private weak var pendingSnapPage: PageCanvasView?
    /// Light haptic confirming a hold has armed a shape snap.
    private let snapFeedback = UIImpactFeedbackGenerator(style: .light)

    /// Apple Pencil double-tap / squeeze bridge (P2-06).
    private let pencilInteraction = PencilInteractionController()

    private let previewCache = PagePreviewCache()

    /// Pool of reusable live page views. Grows to the peak number of concurrently-visible
    /// pages; entries are reused (not trimmed), and `ensureVisibleCellsLive` reclaims
    /// orphaned views so the binding set (`liveByPage`) can't leak.
    private var livePool: [PageCanvasView] = []
    /// pageID -> the live view currently rendering it (subset of `livePool`).
    private var liveByPage: [UUID: PageCanvasView] = [:]

    /// Debounces drawing changes before they reach the document (X-10, Task 30).
    private lazy var autosave = AutosaveCoordinator(document: document)

    /// Combine subscriptions (currently: tool-change observation of `tools`).
    private var cancellables: Set<AnyCancellable> = []

    /// Horizontal inset so the page sits centered with margins like the placeholder.
    private let pageMargin: CGFloat = 56

    /// "Page n of N" pill, bottom-trailing.
    private let pageIndicatorLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .footnote)   // Dynamic Type (X-07)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.backgroundColor = .secondarySystemBackground
        label.layer.cornerRadius = 12
        label.layer.masksToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isAccessibilityElement = true
        return label
    }()

    /// One-finger scroll strip on the right edge (the main canvas scrolls with two
    /// fingers only). Lets the user scroll without moving the hand holding the Pencil.
    private lazy var scrollHandle = ScrollHandleView(scrollView: collectionView)

    /// Horizontal thumbnail strip (collapsible) for fast navigation (P2-07).
    private lazy var navigator: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 8
        layout.sectionInset = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        layout.itemSize = CGSize(width: 54, height: 72)
        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.backgroundColor = .secondarySystemBackground
        cv.showsHorizontalScrollIndicator = false
        cv.register(PageCell.self, forCellWithReuseIdentifier: PageCell.reuseID)
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.isHidden = true
        cv.accessibilityIdentifier = "pageNavigator"
        return cv
    }()

    /// Backing store for the pencil-only drawing policy flag (P2-05).
    private var _pencilOnly = false

    /// Whether infinite-next-page auto-append is on (default on, spec §3).
    // Disabled per user request — auto-appending a page while drawing near the bottom
    // was jarring and, combined with the reload it triggered, churned live pages. Pages
    // are added with the "+" button. (Deviates from BIBLE §3 default-on by request.)
    var infiniteNextPageEnabled = false
    /// Guards against re-appending while one auto-append is already in flight.
    private var isAutoAppending = false

    /// True once `flushAndClose()` has run, so the multiple teardown hooks
    /// (`viewDidDisappear`, `NotebookHostView.dismantleUIViewController`) close the
    /// document exactly once. `UIDocument.close` on an already-closed document is
    /// undefined, so this guard plus the `documentState` check in `flushAndClose`
    /// prevents a double-close.
    private var didFlushAndClose = false
    /// Last integer visible page index reflected in the navigator highlight; used to
    /// refresh the strip only when the visible page actually changes during a scroll.
    private var lastIndicatedPage = -1
    /// Last collection bounds the page sizes were computed for. The flow layout caches
    /// item sizes, so when the view settles to its real size (or on rotation), we must
    /// invalidate or pages keep a stale size.
    private var lastLaidOutSize: CGSize = .zero

    private(set) lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 14
        layout.sectionInset = UIEdgeInsets(top: 14, left: 0, bottom: 14, right: 0)
        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.backgroundColor = .systemGroupedBackground
        cv.alwaysBounceVertical = true
        cv.delaysContentTouches = false
        cv.register(PageCell.self, forCellWithReuseIdentifier: PageCell.reuseID)
        return cv
    }()

    init(document: SketchbookDocument, tools: ToolController) {
        self.document = document
        self.tools = tools
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        // Test hook: synthetic XCUITest pinches don't reliably drive the zoom recognizer,
        // so allow a launch argument to start zoomed out to verify the tiling/render path.
        if ProcessInfo.processInfo.arguments.contains("-uiTestZoomOut") {
            globalZoom = 0.4
        }
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        // Pinch anywhere on the notebook to change the global zoom (P2-08). It rides
        // alongside the collection's own scroll pan (simultaneous), and since each
        // page canvas has scrolling/zooming disabled, a two-finger gesture reaches this
        // recognizer rather than being captured by a page.
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        collectionView.addGestureRecognizer(pinch)
        // Scrolling the notebook requires TWO fingers. This is what makes one finger
        // ALWAYS draw: a single touch can never be captured by the collection's pan, so
        // it can't get latched into "single-touch scrolls pages" after a mixed gesture.
        // And when the user starts a stroke and lands a second finger (even out in the
        // gutter) to scroll, the two-finger pan recognizes and cancels the in-progress
        // stroke (cancelsTouchesInView), so no stray line is left behind. (Reported bug:
        // a half-on-page/half-in-gutter two-finger scroll drew a stray line and then
        // single touches scrolled instead of writing.)
        collectionView.panGestureRecognizer.minimumNumberOfTouches = 2
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        // One-finger scroll strip pinned to the right edge, over the collection.
        scrollHandle.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollHandle)
        NSLayoutConstraint.activate([
            scrollHandle.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollHandle.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollHandle.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scrollHandle.widthAnchor.constraint(equalToConstant: 30),
        ])

        navigator.dataSource = self
        navigator.delegate = self
        view.addSubview(navigator)
        view.addSubview(pageIndicatorLabel)
        NSLayoutConstraint.activate([
            navigator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navigator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            navigator.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            navigator.heightAnchor.constraint(equalToConstant: 88),
            pageIndicatorLabel.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            pageIndicatorLabel.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            pageIndicatorLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
            pageIndicatorLabel.heightAnchor.constraint(equalToConstant: 28),
        ])
        updatePageIndicator()

        // When the active tool changes (pen/eraser/color/width), push it to every
        // on-screen live canvas so the next stroke uses it immediately (P2-02/03/04).
        tools.objectWillChange
            .sink { [weak self] _ in
                // `objectWillChange` fires *before* `tools.currentTool` recomputes;
                // hop to the next runloop so the new tool is read after the update.
                Task { @MainActor in self?.applyCurrentToolToVisibleCanvases() }
            }
            .store(in: &cancellables)

        // Configure the shared notebook-level undo manager (P2-09, X-13).
        // levelsOfUndo = 0 means unlimited depth (X-13 deep undo requirement).
        notebookUndoManager.levelsOfUndo = 0
        notebookUndoManager.groupsByEvent = true
        // Selector-based observers are main-actor-safe: NotificationCenter delivers
        // them on the posting thread, and since UndoManager posts on the main thread,
        // `undoStateDidChange` always runs on the main actor (no hop needed).
        NotificationCenter.default.addObserver(
            self, selector: #selector(undoStateDidChange),
            name: .NSUndoManagerDidCloseUndoGroup, object: notebookUndoManager)
        NotificationCenter.default.addObserver(
            self, selector: #selector(undoStateDidChange),
            name: .NSUndoManagerDidUndoChange, object: notebookUndoManager)
        NotificationCenter.default.addObserver(
            self, selector: #selector(undoStateDidChange),
            name: .NSUndoManagerDidRedoChange, object: notebookUndoManager)

        // Apple Pencil double-tap / squeeze → tool actions (P2-06).
        pencilInteraction.onDoubleTap = { [weak self] action in
            self?.applyPencilAction(action)
        }
        pencilInteraction.onSqueeze = { [weak self] action in
            self?.applyPencilAction(action)
        }
        pencilInteraction.install(on: view)

        // Force-save on backgrounding (X-10, Task 30).
        installAutosaveLifecycle()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        refreshUndoToolbarState()   // <- appended in Task 25
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || isBeingDismissed {
            flushAndClose()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = collectionView.bounds.size
        guard size.width > 0, size.height > 0,
              abs(size.width - lastLaidOutSize.width) > 0.5
                || abs(size.height - lastLaidOutSize.height) > 0.5 else { return }
        let current = lastLaidOutSize == .zero ? 0 : visiblePageIndex
        lastLaidOutSize = size
        // Item sizes depend on the collection bounds (fit-to-viewport); recompute now
        // that the real size is known, then keep the current page centered.
        collectionView.collectionViewLayout.invalidateLayout()
        // The page base size depends on the collection width (rotation / Split View /
        // Slide Over change it). Refresh every LIVE page's base so its ink re-scales to
        // the new cell size instead of staying pinned to the old size (mis-scaled/clipped
        // until recycled).
        refreshLivePageBaseSizes()
        DispatchQueue.main.async { [weak self] in
            self?.scrollToPage(current, animated: false)
            self?.ensureVisibleCellsLive()
        }
    }

    /// Re-applies the (width-dependent) base size to every live page after a bounds change.
    private func refreshLivePageBaseSizes() {
        for (pageID, page) in liveByPage {
            guard let index = document.manifest.pages.firstIndex(where: { $0.id == pageID })
            else { continue }
            page.pageBaseSize = baseSize(forPageAt: index)
        }
    }

    // MARK: - Undo / redo (P2-09, X-13)

    /// Toolbar-button + key-command undo. The shared manager is the same one the
    /// three-finger system gesture targets, so all three paths stay in sync.
    @objc func performUndo() {
        closeOpenUndoGroup()
        if notebookUndoManager.canUndo { notebookUndoManager.undo() }
        refreshUndoToolbarState()
    }

    @objc func performRedo() {
        closeOpenUndoGroup()
        if notebookUndoManager.canRedo { notebookUndoManager.redo() }
        refreshUndoToolbarState()
    }

    /// `groupsByEvent` opens a top-level group on the first registration in a
    /// run-loop turn and relies on the run loop to close it at the turn's end. If
    /// undo/redo is invoked *within that same turn* — before the run loop returns to
    /// the manager's close observer — the group is still open and `undo()`/`redo()`
    /// is a silent no-op (the symptom behind P2-09/X-13). Closing the dangling group
    /// here makes undo/redo fire deterministically regardless of run-loop timing.
    private func closeOpenUndoGroup() {
        guard notebookUndoManager.groupsByEvent,
              notebookUndoManager.groupingLevel > 0 else { return }
        notebookUndoManager.endUndoGrouping()
    }

    @objc private func undoStateDidChange() { refreshUndoToolbarState() }

    /// Pushes the manager's current can-undo / can-redo into the SwiftUI toolbar.
    /// `onUndoStateChanged` is set by `NotebookView` when it builds the toolbar.
    func refreshUndoToolbarState() {
        onUndoStateChanged?(notebookUndoManager.canUndo, notebookUndoManager.canRedo)
    }

    var onUndoStateChanged: ((Bool, Bool) -> Void)?

    /// Set by `NotebookView` to surface the toolbar's color palette/popover (P2-06).
    var onShowColorPalette: (() -> Void)?

    // `canBecomeFirstResponder` is already overridden to `true` in Task 22 (needed
    // for key commands + the 3-finger gestures).

    override var keyCommands: [UIKeyCommand]? {
        let undo = UIKeyCommand(input: "z", modifierFlags: .command,
                                action: #selector(performUndo))
        undo.title = "Undo"
        let redo = UIKeyCommand(input: "z", modifierFlags: [.command, .shift],
                                action: #selector(performRedo))
        redo.title = "Redo"
        if #available(iOS 15.0, *) {
            undo.wantsPriorityOverSystemBehavior = true
            redo.wantsPriorityOverSystemBehavior = true
        }
        return [undo, redo]
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(performUndo) { return notebookUndoManager.canUndo }
        if action == #selector(performRedo) { return notebookUndoManager.canRedo }
        return super.canPerformAction(action, withSender: sender)
    }

    // MARK: - Page geometry

    /// Notebook-wide zoom factor (P2-08). 1× fills the viewport width (minus padding);
    /// below 1× the pages tile smaller and several fit on screen; above 1× they enlarge.
    /// It scales every page CELL uniformly, so pages stay a consistent, continuous
    /// document rather than independently-zoomed entities.
    private(set) var globalZoom: CGFloat = 1
    private let minZoom: CGFloat = 0.35
    private let maxZoom: CGFloat = 3

    /// The page's display size at 1× — fills the collection width minus the side
    /// padding, preserving the paper aspect ratio. This is also the ink coordinate
    /// space (see `PageCanvasView.pageBaseSize`).
    func baseSize(forPageAt index: Int) -> CGSize {
        let native = document.paperSpec(forPageAt: index).renderSize
        let availW = max(1, collectionView.bounds.width - pageMargin * 2)
        let scale = availW / native.width
        return CGSize(width: native.width * scale, height: native.height * scale)
    }

    /// Layout size for the page at `index` = its 1× base size scaled by the global zoom.
    func cellSize(forItemAt index: Int) -> CGSize {
        let base = baseSize(forPageAt: index)
        return CGSize(width: base.width * globalZoom, height: base.height * globalZoom)
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .changed else { return }
        let proposed = globalZoom * gesture.scale
        gesture.scale = 1
        applyGlobalZoom(proposed)
    }

    /// Sets the notebook-wide zoom: scales every page cell (re-layout) and every live
    /// canvas (display transform) together, preserving the vertical reading position so
    /// the page under the user stays roughly put as the document grows/shrinks.
    func applyGlobalZoom(_ proposed: CGFloat) {
        let clamped = min(max(proposed, minZoom), maxZoom)
        guard abs(clamped - globalZoom) > 0.0001 else { return }
        let oldHeight = collectionView.contentSize.height
        let ratio = oldHeight > 0 ? collectionView.contentOffset.y / oldHeight : 0

        globalZoom = clamped
        for page in liveByPage.values { page.pageZoom = clamped }
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.layoutIfNeeded()

        let newHeight = collectionView.contentSize.height
        let maxOffset = max(0, newHeight - collectionView.bounds.height)
        var offset = collectionView.contentOffset
        offset.y = max(0, min(ratio * newHeight, maxOffset))
        collectionView.setContentOffset(offset, animated: false)
        updatePageIndicator()
        scrollHandle.refresh()
        ensureVisibleCellsLive()   // a zoom re-layout can strand cells on previews
    }

    // MARK: - Live view pooling

    /// Returns a live view for `pageID`, configuring it from the document on first
    /// mount. Lazily reads the page's drawing data (P2-13) only here.
    func liveView(for pageID: UUID, at index: Int) -> PageCanvasView {
        if let existing = liveByPage[pageID] {
            // Keep the cached view's base size current (the collection width may have
            // changed since it was first mounted, e.g. a rotation).
            existing.pageBaseSize = baseSize(forPageAt: index)
            existing.pageZoom = globalZoom
            return existing
        }

        let pageCanvas = dequeueLiveView()
        let paper = document.paperSpec(forPageAt: index)
        let data = document.drawingData(for: pageID)   // lazy read + cache (Task 15)
        pageCanvas.pageBaseSize = baseSize(forPageAt: index)
        pageCanvas.pageZoom = globalZoom
        pageCanvas.configure(paper: paper, customImage: customImage(for: paper), drawingData: data)
        pageCanvas.apply(tool: tools.currentTool)
        pageCanvas.setDrawingPolicy(pencilOnly ? .pencilOnly : .anyInput)
        pageCanvas.setSharedUndoManager(notebookUndoManager)
        pageCanvas.setHoldToSnapEnabled(shapeSnap.isEnabled)
        // Hold-to-snap (P2-10): a new stroke disarms any pending snap; pausing the
        // pencil arms one (with a light haptic); lifting applies it to that stroke.
        // Arming on a deliberate hold — not on every stroke end — is what stops the
        // assist from firing on incidental pauses.
        // Hold-to-snap (P2-10). A new stroke disarms any pending snap; pausing the
        // pencil arms one (with a light haptic). The snap is NOT applied on lift —
        // `didEndUsingTool` fires BEFORE PencilKit commits the stroke (often by more
        // than one run-loop), so reading/replacing the drawing then snapped the PREVIOUS
        // stroke and dropped the new one. Instead we mark the page pending and apply the
        // snap when the stroke actually COMMITS — the next `drawingDidChange` — which is
        // the moment `canvas.drawing.strokes.last` is guaranteed to be the held stroke.
        pageCanvas.onStrokeBegan = { [weak self] in
            self?.snapArmedPage = nil
            self?.pendingSnapPage = nil
        }
        pageCanvas.onHoldDetected = { [weak self, weak pageCanvas] in
            guard let self, let pageCanvas, self.shapeSnap.isEnabled else { return }
            self.snapArmedPage = pageCanvas
            self.snapFeedback.impactOccurred()
        }
        pageCanvas.onStrokeEnded = { [weak self, weak pageCanvas] in
            guard let self, let pageCanvas, self.snapArmedPage === pageCanvas else { return }
            self.snapArmedPage = nil
            self.pendingSnapPage = pageCanvas
            // Fallback in case the commit `drawingDidChange` already fired before this
            // end-of-tool callback (the opposite ordering): then no further change will
            // arrive, so snap after a short delay. In the normal ordering the commit
            // change fires first and clears `pendingSnapPage`, so this no-ops.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak pageCanvas] in
                guard let self, let pageCanvas, self.pendingSnapPage === pageCanvas else { return }
                self.applyPendingSnap(on: pageCanvas)
            }
        }
        pageCanvas.onDrawingChanged = { [weak self, weak pageCanvas] newData in
            guard let self else { return }
            self.autosave.record(newData, for: pageID)
            self.handleDrawingChangedSideEffects(pageID: pageID, data: newData)
            // The held stroke just committed → snap it now (last stroke is correct here).
            if let pageCanvas, self.pendingSnapPage === pageCanvas {
                self.applyPendingSnap(on: pageCanvas)
            }
        }
        liveByPage[pageID] = pageCanvas
        return pageCanvas
    }

    private func dequeueLiveView() -> PageCanvasView {
        if let spare = livePool.first(where: { spare in
            !liveByPage.values.contains(where: { $0 === spare })
        }) {
            return spare
        }
        let pageCanvas = PageCanvasView()
        livePool.append(pageCanvas)
        return pageCanvas
    }

    /// When a page scrolls off and its live view is reclaimed, snapshot a fresh
    /// preview and release the binding so the pool can reuse the view.
    func releaseLiveView(for pageID: UUID) {
        guard let view = liveByPage[pageID] else { return }
        flushIfDirty(pageID: pageID, view: view)
        // Render the preview at the page's actual display rect (the canvas bounds),
        // not the ink box — otherwise the cell stretches a tiny stroke to page size.
        if !view.canvas.bounds.isEmpty,
           let image = view.canvas.drawing.previewImage(pageRect: view.canvas.bounds) {
            previewCache.setPreview(image, for: pageID)
        }
        view.onDrawingChanged = nil
        view.onStrokeBegan = nil
        view.onHoldDetected = nil
        view.onStrokeEnded = nil
        view.setHoldToSnapEnabled(false)
        if snapArmedPage === view { snapArmedPage = nil }
        if pendingSnapPage === view { pendingSnapPage = nil }
        liveByPage[pageID] = nil
    }

    // MARK: - Edit + autosave wiring

    /// Side effects that must run on every drawing change (preview-cache invalidation
    /// and infinite-next-page check). The actual document write is debounced through
    /// `autosave` (AutosaveCoordinator, Task 30); only side effects run immediately.
    private func handleDrawingChangedSideEffects(pageID: UUID, data: Data) {
        previewCache.invalidate(pageID)
        maybeAutoAppendPage(after: pageID, data: data)
    }

    /// If `pageID` is the last page and ink reaches near its bottom, append a fresh
    /// blank page (spec §3, default on). A user-driven structural change, but it is
    /// undoable like any add (it registers undo through `insertPage`).
    ///
    /// This runs synchronously inside `canvasViewDrawingDidChange`, so inserting the
    /// page here would land its `registerUndo` in the SAME undo group as PencilKit's
    /// stroke undo (`groupsByEvent` coalesces a run-loop turn) — one ⌘Z would undo
    /// both the stroke and the blank auto-page, and we'd also be mutating the
    /// collection mid-drawing-callback. So we set the re-entrancy guard, then defer
    /// the actual insert to the next run-loop turn (a fresh undo group), re-checking
    /// the last-page/threshold condition there in case it changed in the meantime.
    private func maybeAutoAppendPage(after pageID: UUID, data: Data) {
        guard infiniteNextPageEnabled, !isAutoAppending else { return }
        guard shouldAutoAppend(after: pageID, data: data) else { return }
        // Hold the guard across the async boundary so a flurry of change callbacks
        // can't schedule multiple appends before the deferred insert runs.
        isAutoAppending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer { self.isAutoAppending = false }
            // Re-validate against the freshest state: the page set or ink may have
            // changed between scheduling and now (e.g. undo, delete, more drawing);
            // only append if still due. `shouldAutoAppend` short-circuits on the
            // last-page check, so reading live ink here is cheap and safe.
            guard self.infiniteNextPageEnabled,
                  self.shouldAutoAppend(after: pageID,
                                        data: self.currentDrawingData(for: pageID))
            else { return }
            // Create the page but DON'T jump to it — the user is mid-stroke at the
            // bottom; yanking them to the blank page is the reported annoyance.
            self.insertPage(at: nil, focus: false)
        }
    }

    /// True when `pageID` is the last page and its ink reaches within the bottom 10%.
    private func shouldAutoAppend(after pageID: UUID, data: Data) -> Bool {
        guard document.manifest.pages.last?.id == pageID else { return false }
        guard !data.isEmpty, let drawing = try? PKDrawing(data: data),
              !drawing.bounds.isEmpty else { return false }
        let pageHeight = document.paperSpec(forPageAt: document.manifest.pages.count - 1)
            .renderSize.height
        let bottomThreshold = pageHeight * 0.9   // within bottom 10%
        return drawing.bounds.maxY >= bottomThreshold
    }

    /// Latest in-memory ink for a still-live page, else the document's stored data.
    private func currentDrawingData(for pageID: UUID) -> Data {
        if let view = liveByPage[pageID] {
            return view.canvas.drawing.dataRepresentation()
        }
        return document.drawingData(for: pageID)
    }

    /// Saves a live page if its in-memory drawing differs from the document's last
    /// known data, before the cell is recycled (§10). Routes through the coordinator
    /// and immediately flushes so the page reaches the document before the cell
    /// is reused for another page (Task 30 / X-10).
    func flushIfDirty(pageID: UUID, view: PageCanvasView) {
        let current = view.canvas.drawing.dataRepresentation()
        // Only flush if actually dirty relative to the coordinator's pending data or
        // the document's stored data (avoids a spurious setDrawingData on clean pages).
        autosave.record(current, for: pageID)
        autosave.flushAll()
        previewCache.invalidate(pageID)
    }

    // MARK: - Preview rendering for off-screen cells

    /// Preview image for an off-screen page: from the LRU if present, else rendered
    /// from the page's drawing data (read lazily) and cached.
    func previewImage(for pageID: UUID) -> UIImage? {
        if let cached = previewCache.preview(for: pageID) { return cached }
        let data = document.drawingData(for: pageID)
        guard !data.isEmpty, let drawing = try? PKDrawing(data: data) else { return nil }
        // Render at the page's BASE size (the ink coordinate space) so ink keeps its
        // position/scale; the cell's image view scales that to the zoomed cell size.
        // Rendering at the zoomed cell size instead would re-bake the zoom into the
        // raster and distort the ink as the global zoom changes.
        guard let index = document.manifest.pages.firstIndex(where: { $0.id == pageID })
        else { return nil }
        let pageRect = CGRect(origin: .zero, size: baseSize(forPageAt: index))
        guard let image = drawing.previewImage(pageRect: pageRect) else { return nil }
        previewCache.setPreview(image, for: pageID)
        return image
    }

    // MARK: - Visible index

    var visiblePageIndex: Int {
        // The page whose vertical center is closest to the viewport center. Robust to the
        // gaps between (tall) pages: `indexPathForItem(at:)` returns nil in a gap and the
        // old code fell back to page 0, which made the indicator read "Page 1" mid-scroll.
        let centerY = collectionView.contentOffset.y + collectionView.bounds.height / 2
        let count = document.manifest.pages.count
        var best = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for indexPath in collectionView.indexPathsForVisibleItems where indexPath.item < count {
            guard let attr = collectionView.collectionViewLayout
                .layoutAttributesForItem(at: indexPath) else { continue }
            let distance = abs(attr.frame.midY - centerY)
            if distance < bestDistance { bestDistance = distance; best = indexPath.item }
        }
        return best
    }

    // MARK: - Shared helpers (used by Tasks 25–28)

    /// The currently-visible main-collection cell for the page at `index`, if any.
    func visibleCell(forPageAt index: Int) -> PageCell? {
        collectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? PageCell
    }

    /// Resolves a `.custom` paper template's image (PDF first page or raster) from
    /// the package; nil for non-custom templates or a missing reference.
    func customImage(for spec: PaperSpec) -> UIImage? {
        guard spec.template == .custom, let ref = spec.customRef else { return nil }
        let url = document.fileURL.appendingPathComponent(ref)
        if url.pathExtension.lowercased() == "pdf" {
            if let doc = PDFDocument(url: url), let page = doc.page(at: 0) {
                return page.thumbnail(of: spec.renderSize, for: .mediaBox)
            }
            return nil
        } else {
            return UIImage(contentsOfFile: url.path)
        }
    }

    /// Applies the current tool to every on-screen live canvas (after a tool change).
    func applyCurrentToolToVisibleCanvases() {
        let tool = tools.currentTool
        for cell in collectionView.visibleCells {
            (cell as? PageCell)?.liveView?.apply(tool: tool)
        }
    }

    // MARK: - Apple Pencil system actions (P2-06)

    /// Remembers the pen selected before switching to the eraser, so the system
    /// "switch to previous tool" action can return to it.
    private var previousPenSelection: ToolSelection?

    private func applyPencilAction(_ action: UIPencilPreferredAction) {
        switch action {
        case .switchEraser:
            if case .pen = tools.settings.selected {
                previousPenSelection = tools.settings.selected
            }
            tools.select(.eraser)
        case .switchPrevious:
            if case .eraser = tools.settings.selected,
               let previous = previousPenSelection {
                tools.select(previous)
            } else if case .pen = tools.settings.selected {
                // No eraser active: toggle to eraser and remember the pen.
                previousPenSelection = tools.settings.selected
                tools.select(.eraser)
            }
        case .showColorPalette, .showContextualPalette:
            onShowColorPalette?()
        case .showInkAttributes:
            // No in-app ink-attributes panel; treat as no-op.
            break
        case .runSystemShortcut:
            // System-level shortcut; the OS handles it; no app action.
            break
        case .ignore:
            break
        @unknown default:
            break
        }
        applyCurrentToolToVisibleCanvases()
    }

    /// Apple Pencil Pro barrel-roll angle for `touch`, or `nil` if unsupported.
    /// `rollAngle` is `0` on hardware without the sensor — feature-detect by
    /// checking the touch type and a non-zero reading before using it.
    func barrelRollAngle(for touch: UITouch) -> CGFloat? {
        guard touch.type == .pencil else { return nil }
        let angle = touch.rollAngle
        return angle == 0 ? nil : angle
    }
}

// MARK: - Data source

extension NotebookViewController: UICollectionViewDataSource {
    func collectionView(_ collectionView: UICollectionView,
                        numberOfItemsInSection section: Int) -> Int {
        document.manifest.pages.count
    }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PageCell.reuseID, for: indexPath) as! PageCell
        let index = indexPath.item
        let pageID = document.manifest.pages[index].id
        let paper = document.paperSpec(forPageAt: index)

        if collectionView === navigator {
            // Thumbnails are always raster previews (never live canvases).
            cell.showPreview(previewImage(for: pageID), paper: paper, customImage: customImage(for: paper))
            cell.contentView.layer.borderWidth = (index == visiblePageIndex) ? 2 : 0.5
            cell.contentView.layer.borderColor = (index == visiblePageIndex)
                ? UIColor.tintColor.cgColor : UIColor.separator.cgColor
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = "Go to page \(index + 1)"
            return cell
        }

        // Main collection: live page. UIKit calls cellForItemAt only for
        // (near-)visible cells, so mount live here and demote in didEndDisplaying.
        let live = liveView(for: pageID, at: index)
        cell.onFlush = { [weak self] pageID, data in
            // Route recycle-flush through the coordinator so it is coalesced with
            // any in-flight debounce and written exactly once (Task 30 / X-10).
            self?.autosave.record(data, for: pageID)
        }
        cell.showLive(live, pageID: pageID)
        return cell
    }
}

// MARK: - Pinch-zoom gesture coexistence

extension NotebookViewController: UIGestureRecognizerDelegate {
    /// Let the global-zoom pinch recognize alongside the collection's scroll pan so the
    /// user can pinch while the notebook is also scrollable.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

// MARK: - Delegate / flow layout

extension NotebookViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        if collectionView === navigator { return CGSize(width: 54, height: 72) }
        return cellSize(forItemAt: indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        insetForSectionAt section: Int) -> UIEdgeInsets {
        if collectionView === navigator {
            return UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        }
        // Center the page horizontally in the collection (width-fit, scaled by zoom).
        let cellWidth = cellSize(forItemAt: 0).width
        let side = max(pageMargin, (collectionView.bounds.width - cellWidth) / 2)
        return UIEdgeInsets(top: 14, left: side, bottom: 14, right: side)
    }

    func collectionView(_ collectionView: UICollectionView,
                        didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard collectionView === self.collectionView else { return }
        guard let pageCell = cell as? PageCell else { return }
        // CRITICAL: UIKit fires `didEndDisplaying` for cells that are STILL on screen
        // during a layout invalidation (e.g. a pinch-zoom re-layout). Demoting such a
        // cell to a static preview strands its page non-interactive (the reported
        // "page N won't take ink" after zooming). Only demote a cell that has genuinely
        // scrolled out of the visible set.
        if collectionView.visibleCells.contains(cell) { return }
        // Demote the page the cell is ACTUALLY showing (its `livePageID`), not the page
        // at a possibly-stale `indexPath` — a recycled cell may already hold another page.
        guard let pageID = pageCell.livePageID else { return }
        releaseLiveView(for: pageID)
        if let index = document.manifest.pages.firstIndex(where: { $0.id == pageID }) {
            let paper = document.paperSpec(forPageAt: index)
            pageCell.showPreview(previewImage(for: pageID), paper: paper, customImage: customImage(for: paper))
        }
    }

    /// Self-heals stranded cells: any visible page-cell that ended up showing a static
    /// preview (no live canvas) is re-mounted live so it accepts ink. UIKit's display
    /// callbacks can misfire during a zoom re-layout, so we reconcile on settle.
    func ensureVisibleCellsLive() {
        // Reclaim any live view that was detached from its cell (e.g. `prepareForReuse`
        // ran before `didEndDisplaying`, so the release never happened): otherwise its
        // `liveByPage` entry leaks and `dequeueLiveView` allocates a fresh canvas next
        // mount, ratcheting memory up. A re-bound view has a superview, so this only
        // reclaims truly-orphaned ones.
        let orphans = liveByPage.filter { $0.value.superview == nil }.map(\.key)
        for pageID in orphans { releaseLiveView(for: pageID) }

        for cell in collectionView.visibleCells {
            guard let pageCell = cell as? PageCell, pageCell.liveView == nil,
                  let indexPath = collectionView.indexPath(for: cell),
                  indexPath.item < document.manifest.pages.count else { continue }
            let pageID = document.manifest.pages[indexPath.item].id
            let live = liveView(for: pageID, at: indexPath.item)
            pageCell.onFlush = { [weak self] pageID, data in self?.autosave.record(data, for: pageID) }
            pageCell.showLive(live, pageID: pageID)
        }
    }

    func collectionView(_ collectionView: UICollectionView,
                        didSelectItemAt indexPath: IndexPath) {
        guard collectionView === navigator else { return }
        navigator.deselectItem(at: indexPath, animated: false)
        scrollToPage(indexPath.item)
    }
}

// MARK: - Navigator, page indicator, page ops (P2-07)

extension NotebookViewController {
    /// Toggles the thumbnail strip (wired to a toolbar/menu action by NotebookView).
    func toggleNavigator() {
        navigator.isHidden.toggle()
        if !navigator.isHidden { navigator.reloadData() }
    }

    func updatePageIndicator() {
        let total = document.manifest.pages.count
        let current = min(visiblePageIndex + 1, total)
        pageIndicatorLabel.text = "  Page \(current) of \(total)  "
        pageIndicatorLabel.accessibilityLabel = "Page \(current) of \(total)"
    }

    /// Scrolls the main collection to a page and updates the indicator.
    func scrollToPage(_ index: Int, animated: Bool = true) {
        guard index >= 0, index < document.manifest.pages.count else { return }
        let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled
        collectionView.scrollToItem(at: IndexPath(item: index, section: 0),
                                    at: .top, animated: shouldAnimate)
        updatePageIndicator()
    }
}

extension NotebookViewController {
    /// Adds a blank page at the end, registered for undo.
    func addPageAtEnd() {
        insertPage(at: nil)
    }

    /// Inserts a blank page right after the currently visible page.
    func insertPageAfterCurrent() {
        insertPage(at: visiblePageIndex + 1)
    }

    /// Shared insert: programmatic mutation, so register undo manually (spec §7).
    /// `index == nil` appends; otherwise inserts before `index`. When `focus` is false
    /// the view stays put instead of scrolling to the new page — used by the auto-append
    /// (P2-03) so a page is created silently while the user keeps writing, rather than
    /// yanking the canvas to a blank page mid-stroke.
    private func insertPage(at index: Int?, focus: Bool = true) {
        let mgr = notebookUndoManager
        let newID = document.addPage(at: index, paperOverride: nil)
        let insertedIndex = document.manifest.pages.firstIndex { $0.id == newID }
            ?? (document.manifest.pages.count - 1)
        reloadAfterPageChange(focus: focus ? insertedIndex : nil)
        mgr.registerUndo(withTarget: self) { vc in
            vc.removePage(id: newID)
        }
        mgr.setActionName("Add Page")
    }

    /// Deletes the currently visible page (no-op if it is the only page).
    func deleteCurrentPage() {
        let index = visiblePageIndex
        guard document.manifest.pages.count > 1,
              index < document.manifest.pages.count else { return }
        let pageID = document.manifest.pages[index].id
        removePage(id: pageID)
    }

    /// Deletes a page by id and registers the inverse (re-create) for undo.
    private func removePage(id pageID: UUID) {
        guard let index = document.manifest.pages.firstIndex(where: { $0.id == pageID }),
              document.manifest.pages.count > 1 else { return }
        // Capture enough to recreate on undo: position and (currently in-memory) ink.
        let restoreIndex = index
        let restoredData = document.drawingData(for: pageID)
        let mgr = notebookUndoManager

        if let view = liveByPage[pageID] {
            // Clear only the controller-owned hooks, mirroring `releaseLiveView`.
            // Do NOT touch `canvas.delegate`: the view stays in `livePool` and is
            // recycled by `dequeueLiveView()`. Its delegate is its own
            // `PageCanvasView` (set once in init) and must remain intact, or a
            // recycled-after-delete page would stop firing
            // `canvasViewDrawingDidChange` -> `onDrawingChanged` -> autosave.
            view.onDrawingChanged = nil
            view.onStrokeBegan = nil
            view.onHoldDetected = nil
            view.onStrokeEnded = nil
            view.setHoldToSnapEnabled(false)
            if snapArmedPage === view { snapArmedPage = nil }
            if pendingSnapPage === view { pendingSnapPage = nil }
            liveByPage[pageID] = nil
        }
        previewCache.invalidate(pageID)
        document.deletePage(id: pageID)
        reloadAfterPageChange(focus: min(restoreIndex, document.manifest.pages.count - 1))

        mgr.registerUndo(withTarget: self) { vc in
            let recreatedID = vc.document.addPage(at: restoreIndex, paperOverride: nil)
            vc.document.setDrawingData(restoredData, for: recreatedID)
            vc.reloadAfterPageChange(focus: restoreIndex)
            vc.notebookUndoManager.registerUndo(withTarget: vc) { vc2 in
                vc2.removePage(id: recreatedID)
            }
        }
        mgr.setActionName("Delete Page")
    }

    /// Reloads both collections after a page count change. When `index` is non-nil the
    /// focused page is scrolled to (re-centered); when nil the current scroll position
    /// is preserved (auto-append must not move the page under the user's pen).
    private func reloadAfterPageChange(focus index: Int?) {
        let savedOffset = collectionView.contentOffset
        collectionView.reloadData()
        navigator.reloadData()
        collectionView.layoutIfNeeded()
        if let index {
            scrollToPage(max(0, min(index, document.manifest.pages.count - 1)), animated: false)
        } else {
            // Appending happens at the end (above pages are unaffected), so restoring
            // the prior offset keeps the user exactly where they were drawing.
            collectionView.setContentOffset(savedOffset, animated: false)
        }
        updatePageIndicator()
        scrollHandle.refresh()
    }
}

// MARK: - Scroll tracking

extension NotebookViewController {
    /// `scrollViewDidScroll` also fires for page-canvas zoom scrolling and the
    /// navigator; only the main collection updates the indicator + triggers
    /// infinite-next-page.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        updatePageIndicator()
        scrollHandle.refresh()
        ensureVisibleCellsLive()   // cheap no-op unless a cell was stranded on a preview
        // Keep the navigator highlight in sync while scrolling, but cheaply: only
        // when the integer visible page actually changes and the strip is on screen.
        let page = visiblePageIndex
        if page != lastIndicatedPage {
            lastIndicatedPage = page
            if !navigator.isHidden {
                navigator.reloadItems(at: navigator.indexPathsForVisibleItems)
            }
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        ensureVisibleCellsLive()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === collectionView, !decelerate else { return }
        ensureVisibleCellsLive()
    }
}

// MARK: - Per-page paper template (P2-12)

extension NotebookViewController {
    /// A `UIMenu` for changing the focused page's paper. Hang this off a page-chrome
    /// "•••" button or a long-press; selecting a template swaps the background only.
    func paperMenu(forPageAt index: Int) -> UIMenu {
        let current = document.paperSpec(forPageAt: index)
        return PagePaperMenu.menu(current: current) { [weak self] newSpec in
            self?.changePaper(to: newSpec, forPageAt: index)
        }
    }

    /// Applies a new paper override and registers one undo that restores the old
    /// one. Ink is untouched — only the page's background view re-renders (§9).
    func changePaper(to newSpec: PaperSpec, forPageAt index: Int) {
        let oldSpec = document.paperSpec(forPageAt: index)
        // Per-page override is nil when it matches the notebook default.
        let newOverride: PaperSpec? = (newSpec == document.manifest.paper) ? nil : newSpec
        let oldOverride: PaperSpec? = (oldSpec == document.manifest.paper) ? nil : oldSpec

        document.setPaperOverride(newOverride, forPageAt: index)
        refreshPaperBackground(forPageAt: index)

        notebookUndoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.changePaper(to: oldOverride ?? target.document.manifest.paper,
                                   forPageAt: index)
            }
        }
        notebookUndoManager.setActionName("Change Paper")
    }

    /// Re-applies the page's paper to its live cell's `PaperBackgroundView` (Task 16)
    /// and invalidates the off-screen preview so it regenerates with the new paper.
    private func refreshPaperBackground(forPageAt index: Int) {
        guard document.manifest.pages.indices.contains(index) else { return }
        let spec = document.paperSpec(forPageAt: index)
        let pageID = document.manifest.pages[index].id
        previewCache.invalidate(pageID)
        if let cell = visibleCell(forPageAt: index) {
            cell.updatePaper(spec, customImage: customImage(for: spec))
        }
    }
}

// MARK: - Pencil-only (P2-05)

extension NotebookViewController {
    /// When true, finger input scrolls/zooms and only the Pencil draws.
    private(set) var pencilOnly: Bool {
        get { _pencilOnly }
        set { _pencilOnly = newValue }
    }

    func setPencilOnly(_ enabled: Bool) {
        pencilOnly = enabled
        let policy: PKCanvasViewDrawingPolicy = enabled ? .pencilOnly : .anyInput
        for cell in collectionView.visibleCells {
            (cell as? PageCell)?.liveView?.setDrawingPolicy(policy)
        }
    }

    /// Turns hold-to-snap shape assistance on/off (P2-10). Off by default. Toggles
    /// the per-page hold detector on every live canvas so an idle recognizer never
    /// runs when the assist is off, and clears any armed snap.
    func setShapeSnapEnabled(_ enabled: Bool) {
        shapeSnap.isEnabled = enabled
        if !enabled { snapArmedPage = nil; pendingSnapPage = nil }
        for page in liveByPage.values {
            page.setHoldToSnapEnabled(enabled)
        }
        if enabled { snapFeedback.prepare() }
    }

    /// Snaps the now-committed held stroke exactly once. Clears the pending flag FIRST
    /// (so the snap's own `drawingDidChange` cannot re-enter) and defers the actual
    /// replacement one run-loop turn so we never mutate `canvas.drawing` from inside
    /// PencilKit's change callback.
    func applyPendingSnap(on page: PageCanvasView) {
        pendingSnapPage = nil
        DispatchQueue.main.async { [weak self, weak page] in
            guard let self, let page else { return }
            self.shapeSnap.snapLastStroke(on: page.canvas, undoManager: self.notebookUndoManager)
        }
    }
}

// MARK: - Autosave (X-10)

extension NotebookViewController {
    /// Debounces per-page drawing changes before they reach the document, then
    /// lets UIDocument's own autosave persist them. Coalesces a burst of
    /// `canvasViewDrawingDidChange` callbacks into one `setDrawingData` per page.
    @MainActor
    final class AutosaveCoordinator {
        private unowned let document: SketchbookDocument
        private var pending: [UUID: Data] = [:]
        private var timer: Timer?
        private let interval: TimeInterval

        init(document: SketchbookDocument, interval: TimeInterval = 0.75) {
            self.document = document
            self.interval = interval
        }

        /// Records the latest drawing bytes for a page and (re)arms the debounce.
        func record(_ data: Data, for pageID: UUID) {
            pending[pageID] = data
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: interval,
                                         repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushAll() }
            }
        }

        /// Pushes every pending page into the document synchronously. Safe to call
        /// from `record`, on background, and on close. UIDocument's autosave (or
        /// our forced `document.save`) then writes only the dirty pages.
        func flushAll() {
            timer?.invalidate()
            timer = nil
            guard !pending.isEmpty else { return }
            let snapshot = pending
            pending.removeAll()
            for (pageID, data) in snapshot {
                document.setDrawingData(data, for: pageID)
            }
        }
    }
}

// MARK: - Force-save lifecycle (X-10)

extension NotebookViewController {
    /// Call from `viewDidLoad` (Task 22) to start observing backgrounding.
    func installAutosaveLifecycle() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleWillResignActive),
            name: UIApplication.willResignActiveNotification, object: nil)
    }

    @objc private func handleWillResignActive() {
        autosave.flushAll()
        document.save(to: document.fileURL, for: .forOverwriting) { _ in }
    }

    /// The notebook is leaving the screen (back-navigation / dismissal): flush,
    /// save, and close the document so the package's file coordination is released
    /// for the next opener. Idempotent — safe to call from several teardown hooks.
    ///
    /// Back-navigation via a SwiftUI `NavigationStack` pop does NOT set
    /// `isMovingFromParent` / `isBeingDismissed` on the representable-hosted
    /// controller, so `viewDidDisappear`'s guard never fires for the pop. The
    /// reliable hook is `NotebookHostView.dismantleUIViewController` (called when
    /// the representable is torn down); both paths funnel here, guarded so the
    /// document is closed once.
    func flushAndClose() {
        guard !didFlushAndClose else { return }
        // Don't close a document that isn't open (e.g. open failed): closing a
        // `.closed`/never-opened document is a no-op at best and can mis-fire.
        guard !document.documentState.contains(.closed) else {
            didFlushAndClose = true
            return
        }
        didFlushAndClose = true
        autosave.flushAll()
        document.close { _ in }
    }
}

// MARK: - Drawing -> preview helper

extension PKDrawing {
    /// Rasterizes the drawing for an off-screen preview at the page's *display* rect
    /// (the size the live canvas occupies), NOT the ink bounding box. Rendering from
    /// `bounds` (the ink box) and then stretching that image to fill the page cell is
    /// what made small strokes balloon to fill the page. Returns nil for an empty
    /// drawing so a blank page just shows its paper.
    func previewImage(pageRect: CGRect) -> UIImage? {
        guard !bounds.isEmpty, pageRect.width > 0, pageRect.height > 0 else { return nil }
        return image(from: pageRect, scale: 0)
    }
}
