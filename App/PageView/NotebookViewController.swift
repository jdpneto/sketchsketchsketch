import UIKit
import PencilKit
import PDFKit
import Combine
import SketchbookFormat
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

    private let previewCache = PagePreviewCache()

    /// Pool of reusable live page views. Only visible pages hold one; the pool
    /// grows on demand and shrinks implicitly when views are recycled.
    private var livePool: [PageCanvasView] = []
    /// pageID -> the live view currently rendering it (subset of `livePool`).
    private var liveByPage: [UUID: PageCanvasView] = [:]

    /// Combine subscriptions (currently: tool-change observation of `tools`).
    private var cancellables: Set<AnyCancellable> = []

    /// Horizontal inset so the page sits centered with margins like the placeholder.
    private let pageMargin: CGFloat = 24

    private(set) lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 28
        layout.sectionInset = UIEdgeInsets(top: 28, left: 0, bottom: 28, right: 0)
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
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        // When the active tool changes (pen/eraser/color/width), push it to every
        // on-screen live canvas so the next stroke uses it immediately (P2-02/03/04).
        tools.objectWillChange
            .sink { [weak self] _ in
                // `objectWillChange` fires *before* `tools.currentTool` recomputes;
                // hop to the next runloop so the new tool is read after the update.
                Task { @MainActor in self?.applyCurrentToolToVisibleCanvases() }
            }
            .store(in: &cancellables)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    // MARK: - Page geometry

    /// Layout size for the page at `index`, scaled so the page fits the collection
    /// width minus margins, preserving the paper aspect ratio.
    func cellSize(forItemAt index: Int) -> CGSize {
        let paper = document.paperSpec(forPageAt: index)
        let native = paper.renderSize
        let availableWidth = max(1, collectionView.bounds.width - pageMargin * 2)
        let scale = availableWidth / native.width
        return CGSize(width: availableWidth, height: native.height * scale)
    }

    // MARK: - Live view pooling

    /// Returns a live view for `pageID`, configuring it from the document on first
    /// mount. Lazily reads the page's drawing data (P2-13) only here.
    func liveView(for pageID: UUID, at index: Int) -> PageCanvasView {
        if let existing = liveByPage[pageID] { return existing }

        let pageCanvas = dequeueLiveView()
        let paper = document.paperSpec(forPageAt: index)
        let data = document.drawingData(for: pageID)   // lazy read + cache (Task 15)
        pageCanvas.configure(paper: paper, customImage: customImage(for: paper), drawingData: data)
        pageCanvas.apply(tool: tools.currentTool)
        pageCanvas.setDrawingPolicy(.anyInput)
        pageCanvas.setSharedUndoManager(notebookUndoManager)
        // Page-scoped zoom coordination (P2-08): while this page is magnified,
        // disable the outer collection's vertical scrolling so the canvas's own
        // scroll view handles panning within the zoomed page.
        pageCanvas.onZoomChanged = { [weak self] _ in
            self?.recomputeOuterScrollEnabled()
        }
        pageCanvas.onDrawingChanged = { [weak self] newData in
            self?.handleDrawingChanged(pageID: pageID, data: newData)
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
        if let image = view.canvas.drawing.previewImage() {
            previewCache.setPreview(image, for: pageID)
        }
        view.onDrawingChanged = nil
        view.onZoomChanged = nil
        if view.canvas.zoomScale != 1 {
            view.canvas.setZoomScale(1, animated: false)
        }
        liveByPage[pageID] = nil
        recomputeOuterScrollEnabled()
    }

    // MARK: - Edit + autosave wiring

    /// Debounced-by-UIDocument: report the change to the document, which marks the
    /// page dirty and schedules autosave (Task 15 / §10). Invalidate the preview so
    /// the next off-screen render is fresh.
    private func handleDrawingChanged(pageID: UUID, data: Data) {
        document.setDrawingData(data, for: pageID)
        previewCache.invalidate(pageID)
    }

    /// Saves a live page if its in-memory drawing differs from the document's last
    /// known data, before the cell is recycled (§10).
    func flushIfDirty(pageID: UUID, view: PageCanvasView) {
        let current = view.canvas.drawing.dataRepresentation()
        if current != document.drawingData(for: pageID) {
            document.setDrawingData(current, for: pageID)
            previewCache.invalidate(pageID)
        }
    }

    // MARK: - Preview rendering for off-screen cells

    /// Preview image for an off-screen page: from the LRU if present, else rendered
    /// from the page's drawing data (read lazily) and cached.
    func previewImage(for pageID: UUID) -> UIImage? {
        if let cached = previewCache.preview(for: pageID) { return cached }
        let data = document.drawingData(for: pageID)
        guard !data.isEmpty, let drawing = try? PKDrawing(data: data),
              let image = drawing.previewImage() else { return nil }
        previewCache.setPreview(image, for: pageID)
        return image
    }

    // MARK: - Visible index

    var visiblePageIndex: Int {
        let mid = CGPoint(x: collectionView.bounds.midX,
                          y: collectionView.contentOffset.y + collectionView.bounds.midY)
        return collectionView.indexPathForItem(at: mid)?.item ?? 0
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

        // Visible -> live; off-screen -> preview. UIKit calls cellForItemAt only
        // for (near-)visible cells, so mount live here and demote in didEndDisplaying.
        let live = liveView(for: pageID, at: index)
        cell.onFlush = { [weak self] pageID, data in
            self?.handleDrawingChanged(pageID: pageID, data: data)
        }
        cell.showLive(live, pageID: pageID)
        return cell
    }
}

// MARK: - Delegate / flow layout

extension NotebookViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        cellSize(forItemAt: indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView,
                        didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard indexPath.item < document.manifest.pages.count else { return }
        let pageID = document.manifest.pages[indexPath.item].id
        releaseLiveView(for: pageID)
        if let pageCell = cell as? PageCell {
            let paper = document.paperSpec(forPageAt: indexPath.item)
            pageCell.showPreview(previewImage(for: pageID), paper: paper, customImage: customImage(for: paper))
        }
    }
}

// MARK: - Page-scoped zoom coordination (P2-08)

extension NotebookViewController {
    /// Outer vertical scrolling is enabled only when no live page is currently
    /// zoomed in. While any visible page has `zoomScale > 1`, its own scroll view
    /// handles panning within the zoomed content; freezing the collection prevents
    /// a pinch-pan from also scrolling through pages.
    func recomputeOuterScrollEnabled() {
        let anyZoomed = liveByPage.values.contains { $0.canvas.zoomScale > 1.0001 }
        collectionView.isScrollEnabled = !anyZoomed
    }
}

// MARK: - Drawing -> preview helper

extension PKDrawing {
    /// Rasterizes the drawing for an off-screen preview. Returns nil for an empty
    /// drawing (bounds is empty -> image(from:scale:) would be zero-sized).
    func previewImage() -> UIImage? {
        guard !bounds.isEmpty else { return nil }
        return image(from: bounds, scale: 0)
    }
}
