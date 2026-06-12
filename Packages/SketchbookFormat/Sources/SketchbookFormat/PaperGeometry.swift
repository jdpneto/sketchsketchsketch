import Foundation
import CoreGraphics

/// Pure geometry for paper templates, in page points. Rendering (color,
/// dark mode) is the view layer's job — see PaperCanvasView in the app.
public enum PaperGeometry {
    public static let lineSpacing: CGFloat = 24
    public static let gridSpacing: CGFloat = 20
    public static let topMargin: CGFloat = 48
    public static let dotRadius: CGFloat = 1.5

    public static func ruledLineYs(in size: CGSize) -> [CGFloat] {
        guard size.height > topMargin else { return [] }
        return Array(stride(from: topMargin, through: size.height - lineSpacing / 2, by: lineSpacing))
    }

    public static func gridLines(in size: CGSize) -> (xs: [CGFloat], ys: [CGFloat]) {
        guard size.width > 0, size.height > 0 else { return ([], []) }
        return (Array(stride(from: 0, through: size.width, by: gridSpacing)),
                Array(stride(from: 0, through: size.height, by: gridSpacing)))
    }

    public static func dotPositions(in size: CGSize) -> [CGPoint] {
        let (xs, ys) = gridLines(in: size)
        return xs.flatMap { x in ys.map { y in CGPoint(x: x, y: y) } }
    }
}
