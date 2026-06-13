import UIKit
import SketchbookFormat

/// UIKit renderer for one page's paper template, drawn at native page-point size
/// in page coordinates (the hosting cell lays it out at `paper.renderSize`).
/// Mirrors the SwiftUI `PaperCanvasView`: same colors, line widths, and
/// `PaperGeometry` math, and inverts for dark mode (X-06). The `PKCanvasView`
/// on top is transparent, so changing `paper` re-skins the page without touching
/// ink (P2-12).
@MainActor
final class PaperBackgroundView: UIView {
    var paper: PaperSpec { didSet { setNeedsDisplay() } }
    /// Resolved custom-template image (PDF/PNG), supplied by the caller for `.custom`.
    var customImage: UIImage? { didSet { setNeedsDisplay() } }

    init(paper: PaperSpec) {
        self.paper = paper
        super.init(frame: CGRect(origin: .zero, size: paper.renderSize))
        isOpaque = true
        contentMode = .redraw
    }

    /// Pooled/recycled construction default (cells dequeue then `configure`/set `paper`).
    convenience init() {
        self.init(paper: PaperSpec(template: .blank, customRef: nil, size: .a4, orientation: .portrait))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }
    private var paperColor: UIColor { isDark ? UIColor(white: 0.12, alpha: 1) : .white }
    private var lineColor: UIColor {
        isDark ? UIColor(white: 0.30, alpha: 1)
               : UIColor(red: 0.75, green: 0.82, blue: 0.92, alpha: 1)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.userInterfaceStyle != previous?.userInterfaceStyle {
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let pageSize = paper.renderSize

        paperColor.setFill()
        ctx.fill(CGRect(origin: .zero, size: pageSize))

        switch paper.template {
        case .blank:
            break
        case .ruled:
            lineColor.setStroke()
            ctx.setLineWidth(0.7)
            for y in PaperGeometry.ruledLineYs(in: pageSize) {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: pageSize.width, y: y))
            }
            ctx.strokePath()
        case .grid:
            lineColor.setStroke()
            ctx.setLineWidth(0.5)
            let (xs, ys) = PaperGeometry.gridLines(in: pageSize)
            for x in xs {
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: pageSize.height))
            }
            for y in ys {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: pageSize.width, y: y))
            }
            ctx.strokePath()
        case .dotted:
            lineColor.setFill()
            let r = PaperGeometry.dotRadius
            for dot in PaperGeometry.dotPositions(in: pageSize) {
                ctx.fillEllipse(in: CGRect(x: dot.x - r, y: dot.y - r,
                                           width: r * 2, height: r * 2))
            }
        case .custom:
            if let image = customImage {
                image.draw(in: CGRect(origin: .zero, size: pageSize))
            }
        }
    }
}
