import SwiftUI
import SketchbookFormat

/// Draws a paper template at any scale. Used by the page placeholder (P1-14)
/// and notebook thumbnails. Adapts line colors to dark mode (X-06).
struct PaperCanvasView: View {
    let paper: PaperSpec
    var customImage: UIImage? = nil   // resolved by the caller for .custom

    @Environment(\.colorScheme) private var colorScheme

    private var paperColor: Color {
        colorScheme == .dark ? Color(white: 0.12) : .white
    }
    private var lineColor: Color {
        colorScheme == .dark ? Color(white: 0.30) : Color(red: 0.75, green: 0.82, blue: 0.92)
    }

    var body: some View {
        Canvas { context, canvasSize in
            let pageSize = paper.renderSize
            let scale = min(canvasSize.width / pageSize.width,
                            canvasSize.height / pageSize.height)
            context.scaleBy(x: scale, y: scale)
            context.fill(Path(CGRect(origin: .zero, size: pageSize)), with: .color(paperColor))

            switch paper.template {
            case .blank, .custom:
                break
            case .ruled:
                var path = Path()
                for y in PaperGeometry.ruledLineYs(in: pageSize) {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: pageSize.width, y: y))
                }
                context.stroke(path, with: .color(lineColor), lineWidth: 0.7)
            case .grid:
                var path = Path()
                let (xs, ys) = PaperGeometry.gridLines(in: pageSize)
                for x in xs {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: pageSize.height))
                }
                for y in ys {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: pageSize.width, y: y))
                }
                context.stroke(path, with: .color(lineColor), lineWidth: 0.5)
            case .dotted:
                var path = Path()
                for dot in PaperGeometry.dotPositions(in: pageSize) {
                    path.addEllipse(in: CGRect(x: dot.x - PaperGeometry.dotRadius,
                                               y: dot.y - PaperGeometry.dotRadius,
                                               width: PaperGeometry.dotRadius * 2,
                                               height: PaperGeometry.dotRadius * 2))
                }
                context.fill(path, with: .color(lineColor))
            }

            if paper.template == .custom, let cgImage = customImage?.cgImage {
                context.draw(Image(decorative: cgImage, scale: 1),
                             in: CGRect(origin: .zero, size: pageSize))
            }
        }
        .aspectRatio(paper.renderSize.width / paper.renderSize.height, contentMode: .fit)
    }
}
