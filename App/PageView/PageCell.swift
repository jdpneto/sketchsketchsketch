import UIKit
import PencilKit
import SketchbookFormat

/// One row of the notebook collection. A cell is either **live** (hosts an
/// interactive `PageCanvasView` lent by the controller) or **preview** (a static
/// paper background + raster ink image). Recycling a live cell flushes its page
/// if dirty before the controller takes the live view back.
@MainActor
final class PageCell: UICollectionViewCell {
    static let reuseID = "PageCell"

    /// The live page currently mounted in this cell, if any. The controller owns
    /// the lifecycle; the cell only parents/un-parents the view.
    private(set) var liveView: PageCanvasView?

    /// The page id of the currently-mounted live view, captured at `showLive`.
    private(set) var livePageID: UUID?

    /// Called by the controller right before this cell is recycled so the live
    /// page can be saved if it changed. Set when a live view is mounted.
    var onFlush: ((UUID, Data) -> Void)?

    private let background = PaperBackgroundView()
    private let previewImageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        background.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.contentMode = .scaleToFill
        contentView.addSubview(background)
        contentView.addSubview(previewImageView)
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            background.topAnchor.constraint(equalTo: contentView.topAnchor),
            background.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            previewImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            previewImageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            previewImageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            previewImageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Mounts an interactive page. The controller is responsible for having
    /// configured `view` (paper, drawing) before handing it over.
    func showLive(_ view: PageCanvasView, pageID: UUID) {
        guard liveView !== view else { livePageID = pageID; return }
        flushIfDirty()
        liveView?.removeFromSuperview()
        previewImageView.isHidden = true
        previewImageView.image = nil
        background.isHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentView.topAnchor),
            view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        liveView = view
        livePageID = pageID
    }

    /// Shows a static preview: the paper template, with the cached ink image (if
    /// any) on top. A `nil` image is a blank page — still shows its paper.
    func showPreview(_ image: UIImage?, paper: PaperSpec, customImage: UIImage?) {
        flushIfDirty()
        liveView?.removeFromSuperview()
        liveView = nil
        livePageID = nil
        onFlush = nil
        background.paper = paper
        background.customImage = customImage
        background.isHidden = false
        previewImageView.image = image
        previewImageView.isHidden = (image == nil)
    }

    /// Re-skins this cell's paper in place (P2-12): forwards to the live page if
    /// mounted, otherwise updates the preview background.
    func updatePaper(_ paper: PaperSpec, customImage: UIImage?) {
        if let liveView {
            liveView.updatePaper(paper, customImage: customImage)
        } else {
            background.paper = paper
            background.customImage = customImage
        }
    }

    /// Saves the live page before recycling, then detaches the live view so the
    /// controller can re-lend it elsewhere.
    func flushIfDirty() {
        guard let live = liveView, let pageID = livePageID else { return }
        onFlush?(pageID, live.canvas.drawing.dataRepresentation())
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        flushIfDirty()
        liveView?.removeFromSuperview()
        liveView = nil
        livePageID = nil
        onFlush = nil
        previewImageView.image = nil
        previewImageView.isHidden = true
        background.isHidden = false
        background.customImage = nil
    }
}
