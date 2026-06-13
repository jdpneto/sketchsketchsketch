import CoreGraphics
import Foundation

/// Recorded / synthesized hand-jittered point sets used as golden inputs.
/// `jit` is a fixed deterministic jitter sequence so tests never flake.
enum TestStrokes {
    static let jit: [CGFloat] = [1, -2, 2, -1, 1, 3, -2, 1, -1, 2, -3, 1,
                                 2, -1, 1, -2, 3, -1, 1, -2, 2, 1, -1, 2]

    /// A wobbly straight segment from (0,0) to (200,0), small vertical noise.
    static let noisyLine: [CGPoint] = [
        CGPoint(x: 0, y: 0),   CGPoint(x: 20, y: 3),   CGPoint(x: 40, y: -2),
        CGPoint(x: 61, y: 4),  CGPoint(x: 80, y: -3),  CGPoint(x: 101, y: 2),
        CGPoint(x: 120, y: -1), CGPoint(x: 140, y: 3), CGPoint(x: 160, y: -2),
        CGPoint(x: 181, y: 1), CGPoint(x: 200, y: 0),
    ]

    /// ~24-point closed square, 200x200, hand jitter on every vertex.
    static let jitteredSquare: [CGPoint] = {
        var pts: [CGPoint] = []
        for i in 0..<6 { pts.append(CGPoint(x: CGFloat(i) * 40 + jit[i], y: jit[(i + 12) % 24])) }
        for i in 0..<6 { pts.append(CGPoint(x: 200 + jit[i], y: CGFloat(i) * 40 + jit[(i + 6) % 24])) }
        for i in 0..<6 { pts.append(CGPoint(x: 200 - CGFloat(i) * 40 + jit[i], y: 200 + jit[(i + 18) % 24])) }
        for i in 0..<6 { pts.append(CGPoint(x: jit[i], y: 200 - CGFloat(i) * 40 + jit[(i + 3) % 24])) }
        pts.append(pts[0])   // close the loop
        return pts
    }()

    /// Closed triangle: apex (100,0), bottom-left (0,180), bottom-right (200,180).
    static let jitteredTriangle: [CGPoint] = {
        let verts = [CGPoint(x: 100, y: 0), CGPoint(x: 0, y: 180), CGPoint(x: 200, y: 180)]
        var pts: [CGPoint] = []
        for e in 0..<3 {
            let a = verts[e], b = verts[(e + 1) % 3]
            for k in 0..<8 {
                let t = CGFloat(k) / 8.0
                pts.append(CGPoint(x: a.x + (b.x - a.x) * t + jit[(e * 8 + k) % 24] * 0.5,
                                   y: a.y + (b.y - a.y) * t + jit[(e * 8 + k + 5) % 24] * 0.5))
            }
        }
        pts.append(pts[0])   // close on the jittered first point (self-consistent)
        return pts
    }()

    /// Closed near-circle, radius ~100 about (100,100), 24 jittered samples.
    static let jitteredCircle: [CGPoint] = {
        var pts: [CGPoint] = []
        for i in 0..<24 {
            let a = CGFloat(i) / 24.0 * 2 * .pi
            let r = 100 + jit[i]
            pts.append(CGPoint(x: 100 + r * cos(a), y: 100 + r * sin(a)))
        }
        pts.append(pts[0])
        return pts
    }()

    /// A chaotic open scribble — should never snap to a clean shape.
    static let scribble: [CGPoint] = {
        let seq: [CGFloat] = [10, -8, 15, -20, 30, 5, -25, 18, -12, 22, -30, 14, 9, -19,
                              26, -7, 11, -28, 20, -15, 17, -9, 24, -21, 13, -26, 8, -17, 29, -11]
        var pts: [CGPoint] = []
        var sx: CGFloat = 0, sy: CGFloat = 0
        for (i, d) in seq.enumerated() {
            sx += d
            sy += (i % 2 == 0 ? 1 : -1) * seq[(i + 7) % seq.count]
            pts.append(CGPoint(x: sx, y: sy))
        }
        return pts
    }()

    /// An open arrow: straight shaft (0,0)->(200,0) plus a two-barb head at the tip.
    static let arrow: [CGPoint] = {
        var pts: [CGPoint] = []
        for i in 0...10 { pts.append(CGPoint(x: CGFloat(i) * 20, y: jit[i % 24] * 0.3)) } // shaft
        for i in 1...3 { let t = CGFloat(i) / 3.0; pts.append(CGPoint(x: 200 - 25 * t, y: -15 * t)) }       // barb 1
        for i in 1...3 { let t = CGFloat(i) / 3.0; pts.append(CGPoint(x: 175 + 25 * t, y: -15 + 15 * t)) }  // back to tip
        for i in 1...3 { let t = CGFloat(i) / 3.0; pts.append(CGPoint(x: 200 - 25 * t, y: 15 * t)) }        // barb 2
        return pts
    }()
}
