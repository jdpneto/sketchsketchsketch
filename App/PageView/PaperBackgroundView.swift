import UIKit
import SketchbookFormat

// Caches the template CGPath per (template, size, orientation) so the ~1,290-point
// dotted grid (and ruled/grid paths) are not rebuilt on every redraw.
// Cache is bounded: 5 templates × 2 sizes × 2 orientations = 20 entries max.
@MainActor
private enum PaperUIPathCache {
    private static var cache: [String: CGPath] = [:]

    static func path(for paper: PaperSpec) -> CGPath {
        let key = "\(paper.template.rawValue)|\(paper.size.rawValue)|\(paper.orientation.rawValue)"
        if let cached = cache[key] { return cached }
        let pageSize = paper.renderSize
        let mutable = CGMutablePath()
        switch paper.template {
        case .blank, .custom:
            break
        case .ruled:
            for y in PaperGeometry.ruledLineYs(in: pageSize) {
                mutable.move(to: CGPoint(x: 0, y: y))
                mutable.addLine(to: CGPoint(x: pageSize.width, y: y))
            }
        case .grid:
            let (xs, ys) = PaperGeometry.gridLines(in: pageSize)
            for x in xs {
                mutable.move(to: CGPoint(x: x, y: 0))
                mutable.addLine(to: CGPoint(x: x, y: pageSize.height))
            }
            for y in ys {
                mutable.move(to: CGPoint(x: 0, y: y))
                mutable.addLine(to: CGPoint(x: pageSize.width, y: y))
            }
        case .dotted:
            let r = PaperGeometry.dotRadius
            for dot in PaperGeometry.dotPositions(in: pageSize) {
                mutable.addEllipse(in: CGRect(x: dot.x - r, y: dot.y - r,
                                              width: r * 2, height: r * 2))
            }
        }
        let path = mutable as CGPath
        cache[key] = path
        return path
    }
}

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
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: PaperBackgroundView, _) in
            self.setNeedsDisplay()
        }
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

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let pageSize = paper.renderSize
        let viewSize = bounds.size
        guard pageSize.width > 0, pageSize.height > 0,
              viewSize.width > 0, viewSize.height > 0 else { return }

        // The view is laid out at the cell's *display* size (the paper scaled to fit
        // the viewport), but the paper fill and every template path below are authored
        // in native page points. Scale the context so native-coordinate drawing fills
        // the whole view. Without this the paper paints only the native-sized top-left
        // corner and the opaque view shows black everywhere else (the L-shaped void).
        ctx.scaleBy(x: viewSize.width / pageSize.width,
                    y: viewSize.height / pageSize.height)

        paperColor.setFill()
        ctx.fill(CGRect(origin: .zero, size: pageSize))

        switch paper.template {
        case .blank:
            break
        case .ruled:
            lineColor.setStroke()
            ctx.setLineWidth(0.7)
            ctx.addPath(PaperUIPathCache.path(for: paper))
            ctx.strokePath()
        case .grid:
            lineColor.setStroke()
            ctx.setLineWidth(0.5)
            ctx.addPath(PaperUIPathCache.path(for: paper))
            ctx.strokePath()
        case .dotted:
            lineColor.setFill()
            ctx.addPath(PaperUIPathCache.path(for: paper))
            ctx.fillPath()
        case .custom:
            if let image = customImage {
                image.draw(in: CGRect(origin: .zero, size: pageSize))
            }
        }
    }
}
