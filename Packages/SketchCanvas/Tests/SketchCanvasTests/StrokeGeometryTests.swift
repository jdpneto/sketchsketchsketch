import XCTest
import CoreGraphics
@testable import SketchCanvas

final class StrokeGeometryTests: XCTestCase {
    func testPathLengthSumsSegments() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 3, y: 4), CGPoint(x: 3, y: 14)]
        XCTAssertEqual(StrokeGeometry.pathLength(pts), 15, accuracy: 0.0001) // 5 + 10
    }

    func testPathLengthOfSinglePointIsZero() {
        XCTAssertEqual(StrokeGeometry.pathLength([CGPoint(x: 9, y: 9)]), 0)
        XCTAssertEqual(StrokeGeometry.pathLength([]), 0)
    }

    func testResampledHasRequestedCountAndEvenSpacing() {
        // A straight 100-long segment resampled to 11 points => spacing 10.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        let rs = StrokeGeometry.resampled(pts, count: 11)
        XCTAssertEqual(rs.count, 11)
        XCTAssertEqual(rs.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(rs.last, CGPoint(x: 100, y: 0))
        let deltas = zip(rs.dropFirst(), rs).map { $0.x - $1.x }
        XCTAssertTrue(deltas.allSatisfy { abs($0 - 10) < 0.001 })
    }

    func testResampledPreservesCornerArcLength() {
        // An L-shape: 30 right then 40 down (total 70). Resample to 8 => spacing 10.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0), CGPoint(x: 30, y: 40)]
        let rs = StrokeGeometry.resampled(pts, count: 8)
        XCTAssertEqual(rs.count, 8)
        // The 4th sample (arc-length 30) sits exactly at the corner.
        XCTAssertEqual(rs[3].x, 30, accuracy: 0.001)
        XCTAssertEqual(rs[3].y, 0, accuracy: 0.001)
    }

    func testResampledCountOneReturnsExactlyOneMidpoint() {
        // Contract: count == 1 returns exactly one point (the arc-length midpoint),
        // NOT the whole input. Regression guard for the count > 1 guard fall-through.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)]
        let rs = StrokeGeometry.resampled(pts, count: 1)
        XCTAssertEqual(rs.count, 1)
        // Total length 200, midpoint at arc-length 100 => the corner (100,0).
        XCTAssertEqual(rs[0].x, 100, accuracy: 0.001)
        XCTAssertEqual(rs[0].y, 0, accuracy: 0.001)
    }

    func testResampledCountOneOnStraightSegmentIsMidpoint() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        let rs = StrokeGeometry.resampled(pts, count: 1)
        XCTAssertEqual(rs.count, 1)
        XCTAssertEqual(rs[0].x, 50, accuracy: 0.001)
        XCTAssertEqual(rs[0].y, 0, accuracy: 0.001)
    }

    func testResampledNonPositiveCountReturnsEmpty() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        XCTAssertTrue(StrokeGeometry.resampled(pts, count: 0).isEmpty)
        XCTAssertTrue(StrokeGeometry.resampled(pts, count: -3).isEmpty)
    }

    func testBoundingBox() {
        let pts = [CGPoint(x: 5, y: -2), CGPoint(x: -1, y: 7), CGPoint(x: 3, y: 3)]
        XCTAssertEqual(StrokeGeometry.boundingBox(pts), CGRect(x: -1, y: -2, width: 6, height: 9))
    }

    func testIsClosedTrueWhenEndpointsNearlyMeet() {
        // Square-ish loop: ends 3 apart over a ~400 perimeter => closed.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100),
                   CGPoint(x: 0, y: 100), CGPoint(x: 2, y: 2)]
        XCTAssertTrue(StrokeGeometry.isClosed(pts, toleranceFraction: 0.18))
    }

    func testIsClosedFalseForOpenStroke() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]  // gap == length
        XCTAssertFalse(StrokeGeometry.isClosed(pts, toleranceFraction: 0.18))
    }

    func testPerpendicularDistance() {
        // Point (0,5) to the x-axis line (0,0)->(10,0) is 5.
        let d = StrokeGeometry.perpendicularDistance(CGPoint(x: 0, y: 5),
                                                     toLineFrom: CGPoint(x: 0, y: 0),
                                                     to: CGPoint(x: 10, y: 0))
        XCTAssertEqual(d, 5, accuracy: 0.0001)
    }

    func testPerpendicularDistanceDegenerateLineIsPointDistance() {
        let d = StrokeGeometry.perpendicularDistance(CGPoint(x: 3, y: 4),
                                                     toLineFrom: CGPoint(x: 0, y: 0),
                                                     to: CGPoint(x: 0, y: 0))
        XCTAssertEqual(d, 5, accuracy: 0.0001)
    }

    // MARK: dominantCorners

    /// Distance from `p` to the nearest point in `corners` (or `.infinity` if empty).
    private func nearestDistance(to p: CGPoint, in corners: [CGPoint]) -> CGFloat {
        corners.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? .infinity
    }

    /// True if any detected corner lies within `tolerance` of `p`.
    private func hasCorner(near p: CGPoint, in corners: [CGPoint], tolerance: CGFloat) -> Bool {
        nearestDistance(to: p, in: corners) <= tolerance
    }

    func testDominantCornersFindsFourSquareCornersAtTrueLocations() {
        // Hand-jittered closed square, true corners at the 200x200 box corners.
        let corners = StrokeGeometry.dominantCorners(TestStrokes.jitteredSquare, maxCorners: 6)
        XCTAssertEqual(corners.count, 4, "a square has exactly four corners")

        let trueCorners = [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0),
                           CGPoint(x: 200, y: 200), CGPoint(x: 0, y: 200)]
        let tolerance: CGFloat = 15   // generous vs. ~12.7 resample spacing + hand jitter
        for tc in trueCorners {
            XCTAssertTrue(hasCorner(near: tc, in: corners, tolerance: tolerance),
                          "expected a detected corner near \(tc); got \(corners)")
        }
        // Each detected corner must match a DISTINCT true corner (no two collapse).
        for c in corners {
            XCTAssertTrue(trueCorners.contains { hypot($0.x - c.x, $0.y - c.y) <= tolerance },
                          "detected corner \(c) is not near any true square corner")
        }

        // Regression guard: NONE of the corners is the path endpoint. For the
        // closed square the seam is first ≈ last; a phantom-endpoint corner would
        // sit on the duplicated closing point rather than on a real geometric corner.
        let endpoint = TestStrokes.jitteredSquare.last!
        // The endpoint coincides with corner (0,0) here, so instead assert that we
        // got four DISTINCT true-corner matches — a phantom endpoint would have
        // displaced one true corner and produced a duplicate/near-(0,0) cluster.
        let distinctMatches = trueCorners.filter { tc in
            corners.contains { hypot($0.x - tc.x, $0.y - tc.y) <= tolerance }
        }
        XCTAssertEqual(distinctMatches.count, 4,
                       "all four true corners must be matched; endpoint=\(endpoint) corners=\(corners)")
    }

    func testDominantCornersFindsThreeTriangleVerticesAtTrueLocations() {
        let corners = StrokeGeometry.dominantCorners(TestStrokes.jitteredTriangle, maxCorners: 6)
        XCTAssertEqual(corners.count, 3, "a triangle has exactly three corners")

        let trueVerts = [CGPoint(x: 100, y: 0), CGPoint(x: 0, y: 180), CGPoint(x: 200, y: 180)]
        let tolerance: CGFloat = 15
        for v in trueVerts {
            XCTAssertTrue(hasCorner(near: v, in: corners, tolerance: tolerance),
                          "expected a detected corner near vertex \(v); got \(corners)")
        }
        for c in corners {
            XCTAssertTrue(trueVerts.contains { hypot($0.x - c.x, $0.y - c.y) <= tolerance },
                          "detected corner \(c) is not near any true triangle vertex")
        }
    }

    func testDominantCornersOpenLShapeFindsOnlyTheBend() {
        // Open L: straight right to (100,0), then a down-left diagonal leg.
        // The single true corner is the bend at (100,0); the two path ENDPOINTS
        // (0,0) and (0,-100) are NOT corners. The pre-fix code reported a phantom
        // π-angle "corner" at the final endpoint (IEEE -0.0 in atan2), so this
        // asserts exactly one corner, at the bend, and none at either endpoint.
        var l: [CGPoint] = []
        for k in 0...10 { l.append(CGPoint(x: CGFloat(k) * 10, y: 0)) }
        for k in 1...10 { let t = CGFloat(k) / 10; l.append(CGPoint(x: 100 - 100 * t, y: -100 * t)) }

        let corners = StrokeGeometry.dominantCorners(l, maxCorners: 6)
        XCTAssertEqual(corners.count, 1, "an open L-shape has exactly one corner; got \(corners)")

        let bend = CGPoint(x: 100, y: 0)
        XCTAssertTrue(hasCorner(near: bend, in: corners, tolerance: 10),
                      "the one corner must be the bend at \(bend); got \(corners)")

        for endpoint in [l.first!, l.last!] {
            XCTAssertFalse(hasCorner(near: endpoint, in: corners, tolerance: 10),
                           "endpoint \(endpoint) must never be reported as a corner; got \(corners)")
        }
    }

    func testDominantCornersFewForSmoothCircle() {
        // A smooth near-circle has no sharp turns => fewer than 3 dominant corners.
        let corners = StrokeGeometry.dominantCorners(TestStrokes.jitteredCircle, maxCorners: 6)
        XCTAssertLessThan(corners.count, 3)
    }
}
