import Foundation
import CoreGraphics

/// The idealized primitive `ShapeFitter` recognizes for a freehand stroke.
public enum FittedShape: Equatable, Sendable {
    case line(from: CGPoint, to: CGPoint)
    case arrow(from: CGPoint, to: CGPoint)            // shaft start -> head tip
    case rectangle(CGRect)
    case ellipse(in: CGRect)
    case triangle([CGPoint])                          // exactly 3 vertices

    /// Number of segments used to approximate an ellipse as a polyline.
    private static let ellipseSegments = 48

    /// Points to re-stroke an idealized version. Closed shapes repeat the first
    /// point at the end so the re-stroked outline closes cleanly.
    public func idealizedPoints() -> [CGPoint] {
        switch self {
        case let .line(from, to):
            return [from, to]

        case let .arrow(from, to):
            // Shaft start -> tip, then two barbs each returning to the tip.
            let dx = to.x - from.x, dy = to.y - from.y
            let length = (dx * dx + dy * dy).squareRoot()
            guard length > 0 else { return [from, to] }
            let ux = dx / length, uy = dy / length            // unit shaft direction
            let nx = -uy, ny = ux                             // unit normal
            let headLength = min(length * 0.25, 28)
            let headWidth = headLength * 0.6
            // Base of the head, then symmetric barbs on either side.
            let baseX = to.x - ux * headLength, baseY = to.y - uy * headLength
            let barb1 = CGPoint(x: baseX + nx * headWidth, y: baseY + ny * headWidth)
            let barb2 = CGPoint(x: baseX - nx * headWidth, y: baseY - ny * headWidth)
            return [from, to, barb1, to, barb2]

        case let .rectangle(rect):
            let tl = CGPoint(x: rect.minX, y: rect.minY)
            let tr = CGPoint(x: rect.maxX, y: rect.minY)
            let br = CGPoint(x: rect.maxX, y: rect.maxY)
            let bl = CGPoint(x: rect.minX, y: rect.maxY)
            return [tl, tr, br, bl, tl]

        case let .ellipse(rect):
            let cx = rect.midX, cy = rect.midY
            let rx = rect.width / 2, ry = rect.height / 2
            var pts: [CGPoint] = []
            pts.reserveCapacity(Self.ellipseSegments + 1)
            for i in 0..<Self.ellipseSegments {
                let theta = CGFloat(i) / CGFloat(Self.ellipseSegments) * 2 * .pi
                pts.append(CGPoint(x: cx + rx * cos(theta), y: cy + ry * sin(theta)))
            }
            // Close by repeating the exact first point (avoids float rounding at 2π).
            if let first = pts.first { pts.append(first) }
            return pts

        case let .triangle(verts):
            guard verts.count == 3 else { return verts }
            return [verts[0], verts[1], verts[2], verts[0]]
        }
    }

    /// Points to feed a re-stroke so the rendered ink stays crisp.
    ///
    /// `idealizedPoints()` returns only the defining vertices; a `PKStrokePath`
    /// interpolates a smooth spline *through* its control points, so a 4-corner
    /// rectangle would round into a teardrop ("drop") blob. Sampling many points
    /// along each straight edge leaves the spline no room to curve — edges read as
    /// straight and corners stay tight. Ellipses are already a dense smooth ring,
    /// so they pass through unchanged.
    public func strokePolyline(maxSpacing: CGFloat = 4) -> [CGPoint] {
        switch self {
        case .ellipse:
            return idealizedPoints()
        case .line, .arrow, .rectangle, .triangle:
            return Self.densify(idealizedPoints(), maxSpacing: max(1, maxSpacing))
        }
    }

    /// Inserts evenly spaced points along every segment of a polyline so a spline
    /// drawn through the result hugs the straight edges.
    static func densify(_ polyline: [CGPoint], maxSpacing: CGFloat) -> [CGPoint] {
        guard polyline.count >= 2 else { return polyline }
        var out: [CGPoint] = []
        for i in 0..<(polyline.count - 1) {
            let a = polyline[i], b = polyline[i + 1]
            let distance = hypot(b.x - a.x, b.y - a.y)
            let steps = max(1, Int((distance / maxSpacing).rounded(.up)))
            // Emit a..<b (the segment's start through just before its end); the next
            // segment contributes its own start, and the final point is appended once
            // at the very end. This keeps each vertex represented exactly once.
            for s in 0..<steps {
                let t = CGFloat(s) / CGFloat(steps)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        out.append(polyline[polyline.count - 1])
        return out
    }
}
