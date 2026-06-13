import Foundation
import CoreGraphics

/// Internal geometry toolbox shared by the `ShapeFitter` fitters. Pure, no state.
enum StrokeGeometry {
    /// Total polyline arc length.
    static func pathLength(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count > 1 else { return 0 }
        var sum: CGFloat = 0
        for i in 1..<pts.count {
            sum += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
        }
        return sum
    }

    /// The point at half the total arc length along the polyline.
    static func midpoint(_ pts: [CGPoint]) -> CGPoint {
        guard let first = pts.first else { return .zero }
        guard pts.count > 1 else { return first }
        let half = pathLength(pts) / 2
        guard half > 0 else { return first }
        var travelled: CGFloat = 0
        for i in 1..<pts.count {
            let prev = pts[i - 1], next = pts[i]
            let segLen = hypot(next.x - prev.x, next.y - prev.y)
            if travelled + segLen >= half {
                let t = (half - travelled) / segLen
                return CGPoint(x: prev.x + (next.x - prev.x) * t,
                               y: prev.y + (next.y - prev.y) * t)
            }
            travelled += segLen
        }
        return pts[pts.count - 1]
    }

    /// Even arc-length resampling to exactly `count` points (endpoints preserved
    /// for `count >= 2`).
    ///
    /// Contract: returns exactly `count` points for `count >= 1`. `count == 1`
    /// yields the path midpoint (by arc length). `count <= 0` returns `[]`.
    static func resampled(_ pts: [CGPoint], count: Int) -> [CGPoint] {
        guard count > 0 else { return [] }
        guard pts.count > 1 else {
            // 0 or 1 input points: nothing to interpolate; repeat what we have.
            return Array(repeating: pts.first ?? .zero, count: count)
        }
        if count == 1 {
            // Single sample: the arc-length midpoint is the most representative point.
            return [midpoint(pts)]
        }
        let total = pathLength(pts)
        guard total > 0 else { return Array(repeating: pts[0], count: count) }
        let step = total / CGFloat(count - 1)
        var result: [CGPoint] = [pts[0]]
        result.reserveCapacity(count)
        var prev = pts[0]
        var i = 1
        var accumulated: CGFloat = 0
        while result.count < count - 1 && i < pts.count {
            let next = pts[i]
            let segLen = hypot(next.x - prev.x, next.y - prev.y)
            if segLen <= 0 { i += 1; prev = next; continue }
            if accumulated + segLen >= step {
                let need = step - accumulated
                let t = need / segLen
                let np = CGPoint(x: prev.x + (next.x - prev.x) * t,
                                 y: prev.y + (next.y - prev.y) * t)
                result.append(np)
                prev = np
                accumulated = 0
            } else {
                accumulated += segLen
                prev = next
                i += 1
            }
        }
        result.append(pts[pts.count - 1])
        return result
    }

    /// Axis-aligned bounding box of the points.
    static func boundingBox(_ pts: [CGPoint]) -> CGRect {
        guard let first = pts.first else { return .zero }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in pts.dropFirst() {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// True when the endpoint gap is small relative to the path length.
    static func isClosed(_ pts: [CGPoint], toleranceFraction: CGFloat) -> Bool {
        guard let a = pts.first, let b = pts.last else { return false }
        let length = pathLength(pts)
        guard length > 0 else { return false }
        return hypot(a.x - b.x, a.y - b.y) < toleranceFraction * length
    }

    /// Perpendicular distance from `p` to the infinite line through `a` and `b`.
    /// Degenerates to point distance when `a == b`.
    static func perpendicularDistance(_ p: CGPoint, toLineFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        if len == 0 { return hypot(p.x - a.x, p.y - a.y) }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / len
    }

    /// High-curvature vertices, strongest first, non-maximum suppressed.
    ///
    /// Resamples to a fixed resolution, measures the signed turning angle over a
    /// small window, then keeps local maxima above the angle threshold, up to
    /// `maxCorners`.
    ///
    /// Closed strokes (first point ≈ last point) are treated as a cyclic
    /// polyline: the near-duplicate closing point is dropped so the seam is not
    /// double-counted, and turning angles wrap around the seam. This makes a
    /// corner located anywhere — including at the stroke's start — detectable.
    ///
    /// Open strokes use clamped (non-cyclic) indexing, and their two endpoints
    /// are never reported as corners: an endpoint has no turn, so wrapping it
    /// would invent a phantom corner there.
    static func dominantCorners(_ pts: [CGPoint], maxCorners: Int) -> [CGPoint] {
        guard pts.count >= 3, maxCorners > 0 else { return [] }

        // Tuning constants. `window` must exceed `span` so that two genuine
        // corners closer together than the turning window are not both kept by
        // non-maximum suppression while a single corner still wins its window.
        let resolution = 64               // samples along the working polyline
        let span = 3                      // samples looked back / forward to form the turn vectors
        let window = 4                    // non-maximum-suppression half-width (> span)
        let angleThreshold: CGFloat = 0.5 // ~28.6°: minimum turn to count as a corner

        // A closed stroke ends where it began; the explicit closing point is a
        // near-duplicate of the first sample. Drop it before resampling so the
        // seam is represented once, then index cyclically.
        let closed = isClosedForCorners(pts)
        let working = closed ? Array(pts.dropLast()) : pts
        guard working.count >= 3 else { return [] }

        let rs = resampled(working, count: resolution)
        let n = rs.count

        // Turning angle at each sample. For closed strokes every sample has a
        // well-defined back/forward neighbour (wraparound). For open strokes the
        // first/last `span` samples lack a full window, so they stay at angle 0
        // and can never be mistaken for corners.
        var angles = [CGFloat](repeating: 0, count: n)
        for i in 0..<n {
            let backIndex: Int
            let fwdIndex: Int
            if closed {
                backIndex = (i - span + n) % n
                fwdIndex = (i + span) % n
            } else {
                if i - span < 0 || i + span > n - 1 { continue }
                backIndex = i - span
                fwdIndex = i + span
            }
            let a = rs[backIndex]
            let b = rs[i]
            let c = rs[fwdIndex]
            let v1 = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let v2 = CGPoint(x: c.x - b.x, y: c.y - b.y)
            let cross = v1.x * v2.y - v1.y * v2.x
            let dot = v1.x * v2.x + v1.y * v2.y
            angles[i] = abs(atan2(cross, dot))
        }

        // Keep local maxima above threshold. The suppression window wraps for
        // closed strokes so a corner sitting on the seam is not split.
        var candidates: [(index: Int, angle: CGFloat)] = []
        for i in 0..<n {
            guard angles[i] >= angleThreshold else { continue }
            var isLocalMax = true
            for d in (-window)...window where d != 0 {
                let j = closed ? (i + d + n) % n : i + d
                if j < 0 || j > n - 1 { continue }
                if angles[j] > angles[i] { isLocalMax = false; break }
            }
            if isLocalMax { candidates.append((i, angles[i])) }
        }
        candidates.sort { $0.angle > $1.angle }
        return candidates.prefix(maxCorners).map { rs[$0.index] }
    }

    /// Closed-for-corner-detection test: the explicit endpoint is a near-duplicate
    /// of the start relative to the path scale. Uses a generous fraction so a
    /// deliberately-closed fixture reads as closed despite hand jitter, while an
    /// open stroke whose ends happen to drift apart does not.
    private static func isClosedForCorners(_ pts: [CGPoint]) -> Bool {
        guard let a = pts.first, let b = pts.last else { return false }
        let gap = hypot(a.x - b.x, a.y - b.y)
        let length = pathLength(pts)
        guard length > 0 else { return false }
        return gap < 0.02 * length
    }
}
