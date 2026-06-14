import UIKit

/// A dedicated one-finger scroll strip pinned to the right edge of the notebook.
///
/// The main canvas deliberately scrolls only with two fingers (so a single touch can
/// never be captured for scrolling and jam drawing). This strip restores a one-finger
/// scroll affordance in a fixed place on the right — you can drag it with a thumb
/// without moving the hand holding the Pencil. Dragging anywhere in the strip moves the
/// scroll position relatively (like a scrollbar thumb), and the thumb reflects the
/// current position. Touches here never reach a page canvas, so they can't draw.
@MainActor
final class ScrollHandleView: UIView {
    private weak var scrollView: UIScrollView?
    private let thumb = UIView()
    private var dragStartThumbY: CGFloat = 0
    private let thumbWidth: CGFloat = 6
    private let thumbInset: CGFloat = 6
    private let minThumbHeight: CGFloat = 48

    init(scrollView: UIScrollView) {
        self.scrollView = scrollView
        super.init(frame: .zero)
        backgroundColor = .clear
        thumb.backgroundColor = UIColor.secondaryLabel.withAlphaComponent(0.5)
        thumb.layer.cornerRadius = thumbWidth / 2
        addSubview(thumb)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        refresh()
    }

    /// Repositions the thumb to reflect the scroll view's current offset/size. Call from
    /// the owner's `scrollViewDidScroll`, after layout, and after page/zoom changes.
    func refresh() {
        guard let sv = scrollView, bounds.height > 0 else { return }
        let viewport = sv.bounds.height
        let content = max(sv.contentSize.height, viewport)
        let visibleFraction = min(1, viewport / content)
        // Nothing to scroll → hide the strip entirely.
        isHidden = visibleFraction >= 0.999
        guard !isHidden else { return }

        let track = bounds.height
        let thumbH = max(minThumbHeight, track * visibleFraction)
        let maxOffset = max(1, content - viewport)
        let progress = min(1, max(0, sv.contentOffset.y / maxOffset))
        let thumbY = (track - thumbH) * progress
        thumb.frame = CGRect(x: bounds.width - thumbWidth - thumbInset,
                             y: thumbY, width: thumbWidth, height: thumbH)
    }

    private func setOffset(forThumbY thumbY: CGFloat) {
        guard let sv = scrollView else { return }
        let viewport = sv.bounds.height
        let content = max(sv.contentSize.height, viewport)
        let maxOffset = max(1, content - viewport)
        let travel = max(1, bounds.height - thumb.frame.height)
        let progress = min(1, max(0, thumbY / travel))
        sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: progress * maxOffset), animated: false)
        refresh()
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            dragStartThumbY = thumb.frame.minY
        case .changed:
            let dy = gesture.translation(in: self).y
            setOffset(forThumbY: dragStartThumbY + dy)
        default:
            break
        }
    }

    /// A tap jumps the thumb toward the tap location (page-style), so you can flick down
    /// the strip to move through the document quickly.
    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let y = gesture.location(in: self).y - thumb.frame.height / 2
        setOffset(forThumbY: y)
    }
}
