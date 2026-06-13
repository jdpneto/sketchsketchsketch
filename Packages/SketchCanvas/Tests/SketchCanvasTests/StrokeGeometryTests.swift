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

    func testDominantCornersFindsFourForSquare() {
        // Hand-jittered ~24-point closed square => 4 corners.
        let square = TestStrokes.jitteredSquare
        let corners = StrokeGeometry.dominantCorners(square, maxCorners: 6)
        XCTAssertEqual(corners.count, 4)
    }

    func testDominantCornersFindsThreeForTriangle() {
        let corners = StrokeGeometry.dominantCorners(TestStrokes.jitteredTriangle, maxCorners: 6)
        XCTAssertEqual(corners.count, 3)
    }

    func testDominantCornersFewForSmoothCircle() {
        // A smooth ellipse has no sharp turns => fewer than 3 dominant corners.
        let corners = StrokeGeometry.dominantCorners(TestStrokes.jitteredCircle, maxCorners: 6)
        XCTAssertLessThan(corners.count, 3)
    }
}
