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

    /// Even arc-length resampling to exactly `count` points (endpoints preserved).
    static func resampled(_ pts: [CGPoint], count: Int) -> [CGPoint] {
        guard pts.count > 1, count > 1 else { return pts }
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
    /// Resamples to a fixed resolution, measures the signed turning angle over a
    /// small window, then keeps local maxima above ~28°, up to `maxCorners`.
    static func dominantCorners(_ pts: [CGPoint], maxCorners: Int) -> [CGPoint] {
        guard pts.count >= 3, maxCorners > 0 else { return [] }
        let resolution = 64
        let rs = resampled(pts, count: resolution)
        let span = 3            // look this many samples back / forward
        var angles = [CGFloat](repeating: 0, count: rs.count)
        for i in 0..<rs.count {
            let a = rs[max(0, i - span)]
            let b = rs[i]
            let c = rs[min(rs.count - 1, i + span)]
            let v1 = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let v2 = CGPoint(x: c.x - b.x, y: c.y - b.y)
            let cross = v1.x * v2.y - v1.y * v2.x
            let dot = v1.x * v2.x + v1.y * v2.y
            angles[i] = abs(atan2(cross, dot))
        }
        let threshold: CGFloat = 0.5      // ~28.6 degrees
        let window = 4
        var candidates: [(index: Int, angle: CGFloat)] = []
        for i in 0..<rs.count {
            guard angles[i] >= threshold else { continue }
            var isLocalMax = true
            for j in max(0, i - window)...min(rs.count - 1, i + window) where angles[j] > angles[i] {
                isLocalMax = false
                break
            }
            if isLocalMax { candidates.append((i, angles[i])) }
        }
        candidates.sort { $0.angle > $1.angle }
        return candidates.prefix(maxCorners).map { rs[$0.index] }
    }
}
