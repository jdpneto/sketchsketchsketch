import Foundation
import CoreGraphics

public struct ShapeFitter: Sendable {
    public struct Options: Sendable {
        public var closedToleranceFraction: CGFloat   // endpoint gap < this * pathLength => closed
        public var lineResidualTolerance: CGFloat     // max avg perp distance for a line
        public var shapeResidualTolerance: CGFloat    // max avg fit error (fraction of diagonal) for rect/ellipse/triangle
        public var minPathLength: CGFloat             // ignore tiny strokes

        public init(closedToleranceFraction: CGFloat = 0.18,
                    lineResidualTolerance: CGFloat = 6,
                    shapeResidualTolerance: CGFloat = 0.12,
                    minPathLength: CGFloat = 40) {
            self.closedToleranceFraction = closedToleranceFraction
            self.lineResidualTolerance = lineResidualTolerance
            self.shapeResidualTolerance = shapeResidualTolerance
            self.minPathLength = minPathLength
        }

        public static let `default` = Options()
    }

    public let options: Options

    public init(options: Options = .default) {
        self.options = options
    }

    /// Best-fit shape above threshold, or nil if the stroke should stay freehand.
    /// Closed strokes try rectangle/triangle/ellipse; open strokes try arrow then
    /// line. Arrow detection is conservative — uncertain arrows fall back to a line.
    public func fit(points: [CGPoint]) -> FittedShape? {
        guard points.count >= 2 else { return nil }
        guard StrokeGeometry.pathLength(points) >= options.minPathLength else { return nil }

        let closed = StrokeGeometry.isClosed(points, toleranceFraction: options.closedToleranceFraction)
        let diagonal = Self.diagonal(of: points)
        let shapeTolerance = options.shapeResidualTolerance * diagonal

        if closed {
            if let (rect, residual) = rectangleCandidate(points), residual <= shapeTolerance {
                return rect
            }
            if let (triangle, residual) = triangleCandidate(points), residual <= shapeTolerance {
                return triangle
            }
            if let (ellipse, residual) = ellipseCandidate(points), residual <= shapeTolerance {
                return ellipse
            }
            return nil
        }

        // Open stroke: an arrow takes priority over a bare line when its head is clear.
        if let arrow = arrowCandidate(points) {
            return arrow
        }
        if let (line, residual) = lineCandidate(points), residual <= options.lineResidualTolerance {
            return line
        }
        return nil
    }

    // MARK: - Line

    /// Total-least-squares line, returned as a `.line` between the projected
    /// endpoints, paired with the average perpendicular residual.
    func lineCandidate(_ points: [CGPoint]) -> (FittedShape, CGFloat)? {
        guard points.count >= 2 else { return nil }
        let (centroid, direction) = Self.totalLeastSquaresLine(points)
        let (a, b) = Self.projectEndpoints(points, through: centroid, direction: direction)
        guard a != b else { return nil }
        let residual = points
            .map { StrokeGeometry.perpendicularDistance($0, toLineFrom: a, to: b) }
            .reduce(0, +) / CGFloat(points.count)
        return (.line(from: a, to: b), residual)
    }

    /// Returns a point on the best-fit line (the centroid) and a unit direction.
    static func totalLeastSquaresLine(_ pts: [CGPoint]) -> (centroid: CGPoint, direction: CGPoint) {
        let n = CGFloat(pts.count)
        let mx = pts.map(\.x).reduce(0, +) / n
        let my = pts.map(\.y).reduce(0, +) / n
        var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
        for p in pts {
            let dx = p.x - mx, dy = p.y - my
            sxx += dx * dx; syy += dy * dy; sxy += dx * dy
        }
        // Orientation of the principal axis of the point scatter.
        let theta = 0.5 * atan2(2 * sxy, sxx - syy)
        return (CGPoint(x: mx, y: my), CGPoint(x: cos(theta), y: sin(theta)))
    }

    /// Projects every point onto the line and returns the two extreme projections.
    static func projectEndpoints(_ pts: [CGPoint], through c: CGPoint,
                                 direction d: CGPoint) -> (CGPoint, CGPoint) {
        func projection(_ p: CGPoint) -> CGFloat { (p.x - c.x) * d.x + (p.y - c.y) * d.y }
        let ts = pts.map(projection)
        let tmin = ts.min() ?? 0, tmax = ts.max() ?? 0
        return (CGPoint(x: c.x + d.x * tmin, y: c.y + d.y * tmin),
                CGPoint(x: c.x + d.x * tmax, y: c.y + d.y * tmax))
    }

    // MARK: - Rectangle

    /// Axis-aligned rectangle from the bounding box, requiring four dominant
    /// corners, paired with the average point-to-nearest-edge residual.
    func rectangleCandidate(_ points: [CGPoint]) -> (FittedShape, CGFloat)? {
        let corners = StrokeGeometry.dominantCorners(points, maxCorners: 6)
        guard corners.count == 4 else { return nil }
        let box = StrokeGeometry.boundingBox(points)
        guard box.width > 0, box.height > 0 else { return nil }
        let residual = points
            .map { Self.distanceToRectEdges($0, box) }
            .reduce(0, +) / CGFloat(points.count)
        return (.rectangle(box), residual)
    }

    /// Distance from a point to the nearest of the four sides of `rect`.
    static func distanceToRectEdges(_ p: CGPoint, _ rect: CGRect) -> CGFloat {
        let dLeft = abs(p.x - rect.minX)
        let dRight = abs(p.x - rect.maxX)
        let dTop = abs(p.y - rect.minY)
        let dBottom = abs(p.y - rect.maxY)
        return min(min(dLeft, dRight), min(dTop, dBottom))
    }

    /// Bounding-box diagonal length, the normalization scale for shape residuals.
    static func diagonal(of points: [CGPoint]) -> CGFloat {
        let box = StrokeGeometry.boundingBox(points)
        return hypot(box.width, box.height)
    }

    // MARK: - Ellipse

    /// Ellipse inscribed in the bounding box, requiring the stroke be smooth
    /// (fewer than 3 sharp corners), paired with the normalized radial residual
    /// scaled to points. Rejected if a rectangle fits the same points better.
    func ellipseCandidate(_ points: [CGPoint]) -> (FittedShape, CGFloat)? {
        let corners = StrokeGeometry.dominantCorners(points, maxCorners: 6)
        guard corners.count < 3 else { return nil }
        let box = StrokeGeometry.boundingBox(points)
        guard box.width > 0, box.height > 0 else { return nil }
        let ellipseResidual = Self.ellipseResidual(points, box)
        // A rectangle edge fit that is clearly better means this is a boxy shape.
        let rectResidual = points
            .map { Self.distanceToRectEdges($0, box) }
            .reduce(0, +) / CGFloat(points.count)
        guard ellipseResidual < rectResidual else { return nil }
        return (.ellipse(in: box), ellipseResidual)
    }

    /// Average distance (in points) of the stroke from the inscribed ellipse.
    static func ellipseResidual(_ points: [CGPoint], _ rect: CGRect) -> CGFloat {
        let cx = rect.midX, cy = rect.midY
        let rx = rect.width / 2, ry = rect.height / 2
        guard rx > 0, ry > 0 else { return .greatestFiniteMagnitude }
        var sum: CGFloat = 0
        for p in points {
            let nx = (p.x - cx) / rx, ny = (p.y - cy) / ry
            sum += abs(hypot(nx, ny) - 1)   // 0 on the boundary
        }
        return sum / CGFloat(points.count) * ((rx + ry) / 2)
    }

    // MARK: - Triangle

    /// Triangle through the three dominant corners (ordered along the stroke),
    /// paired with the average point-to-nearest-edge residual.
    func triangleCandidate(_ points: [CGPoint]) -> (FittedShape, CGFloat)? {
        let corners = StrokeGeometry.dominantCorners(points, maxCorners: 6)
        guard corners.count == 3 else { return nil }
        let ordered = Self.orderAlongStroke(corners, points: points)
        let residual = points
            .map { Self.distanceToPolygonEdges($0, ordered) }
            .reduce(0, +) / CGFloat(points.count)
        return (.triangle(ordered), residual)
    }

    /// Re-orders vertices by their first appearance along the stroke so the
    /// resulting polygon winds the same way the user drew it.
    static func orderAlongStroke(_ vertices: [CGPoint], points: [CGPoint]) -> [CGPoint] {
        func firstIndex(of v: CGPoint) -> Int {
            var bestIndex = 0
            var bestDistance = CGFloat.greatestFiniteMagnitude
            for (i, p) in points.enumerated() {
                let d = hypot(p.x - v.x, p.y - v.y)
                if d < bestDistance { bestDistance = d; bestIndex = i }
            }
            return bestIndex
        }
        return vertices.sorted { firstIndex(of: $0) < firstIndex(of: $1) }
    }

    /// Distance from a point to the nearest edge of a closed polygon.
    static func distanceToPolygonEdges(_ p: CGPoint, _ verts: [CGPoint]) -> CGFloat {
        guard verts.count >= 2 else { return .greatestFiniteMagnitude }
        var best = CGFloat.greatestFiniteMagnitude
        for i in 0..<verts.count {
            let a = verts[i], b = verts[(i + 1) % verts.count]
            best = min(best, distanceToSegment(p, a, b))
        }
        return best
    }

    /// Distance from a point to a finite segment a-b (clamped to the segment).
    static func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq == 0 { return hypot(p.x - a.x, p.y - a.y) }
        var t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq
        t = max(0, min(1, t))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }

    // MARK: - Arrow

    /// An arrow: a straight shaft prefix plus a short head tail that deviates
    /// from the shaft line. Returns nil (caller falls back to a line) unless a
    /// clean shaft + off-axis head is found.
    func arrowCandidate(_ points: [CGPoint]) -> FittedShape? {
        guard points.count >= 6 else { return nil }
        // Closed strokes are never arrows.
        guard !StrokeGeometry.isClosed(points, toleranceFraction: options.closedToleranceFraction)
        else { return nil }

        let resolution = 48
        let rs = StrokeGeometry.resampled(points, count: resolution)
        let total = StrokeGeometry.pathLength(rs)
        guard total > 0 else { return nil }

        let minHeadFraction: CGFloat = 0.08   // head must be a real feature
        let maxHeadFraction: CGFloat = 0.35   // but small vs. the shaft
        let minHeadDeviation: CGFloat = 12    // head must leave the shaft line

        var best: (shaft: [CGPoint], head: [CGPoint], shaftResidual: CGFloat)?

        let lower = Int(CGFloat(rs.count) * 0.45)
        let upper = Int(CGFloat(rs.count) * 0.90)
        guard lower < upper else { return nil }

        for j in lower...upper {
            let shaft = Array(rs[0...j])
            let head = Array(rs[j...])
            guard shaft.count >= 2, head.count >= 2 else { continue }

            let headFraction = StrokeGeometry.pathLength(head) / total
            guard headFraction >= minHeadFraction, headFraction <= maxHeadFraction else { continue }

            guard let (shaftLine, shaftResidual) = lineCandidate(shaft),
                  case let .line(a, b) = shaftLine,
                  shaftResidual <= options.lineResidualTolerance else { continue }

            // The head must actually peel away from the shaft's line.
            let headDeviation = head
                .map { StrokeGeometry.perpendicularDistance($0, toLineFrom: a, to: b) }
                .max() ?? 0
            guard headDeviation >= minHeadDeviation else { continue }

            if best == nil || shaftResidual < best!.shaftResidual {
                best = (shaft, head, shaftResidual)
            }
        }

        guard let result = best,
              let (shaftLine, _) = lineCandidate(result.shaft),
              case let .line(a, b) = shaftLine else { return nil }

        // Tip = the shaft endpoint nearest the head; tail = the other endpoint.
        let headCentroid = CGPoint(
            x: result.head.map(\.x).reduce(0, +) / CGFloat(result.head.count),
            y: result.head.map(\.y).reduce(0, +) / CGFloat(result.head.count))
        let aIsTip = hypot(a.x - headCentroid.x, a.y - headCentroid.y)
            < hypot(b.x - headCentroid.x, b.y - headCentroid.y)
        let tip = aIsTip ? a : b
        let tail = aIsTip ? b : a
        return .arrow(from: tail, to: tip)
    }
}
