import XCTest
import CoreGraphics
@testable import SketchCanvas

final class FittedShapeTests: XCTestCase {
    func testLineIdealizedPointsAreEndpoints() {
        let shape = FittedShape.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 50))
        XCTAssertEqual(shape.idealizedPoints(), [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 50)])
    }

    func testArrowIdealizedPointsFormShaftPlusTwoBarbs() {
        let shape = FittedShape.arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0))
        let pts = shape.idealizedPoints()
        // shaft tip then two barbs returning to the tip: shaft start, tip, barb1, tip, barb2
        XCTAssertEqual(pts.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(pts.count, 5)
        XCTAssertEqual(pts[1], CGPoint(x: 100, y: 0))  // tip
        XCTAssertEqual(pts[3], CGPoint(x: 100, y: 0))  // back to tip between barbs
        // barbs sit behind the tip (smaller x) and on opposite sides of the shaft
        XCTAssertLessThan(pts[2].x, 100)
        XCTAssertLessThan(pts[4].x, 100)
        XCTAssertEqual(pts[2].y, -pts[4].y, accuracy: 0.0001)
    }

    func testRectangleIdealizedPointsCloseTheLoop() {
        let rect = CGRect(x: 10, y: 20, width: 100, height: 60)
        let pts = FittedShape.rectangle(rect).idealizedPoints()
        XCTAssertEqual(pts.count, 5)
        XCTAssertEqual(pts.first, pts.last)               // closed
        XCTAssertEqual(pts[0], CGPoint(x: 10, y: 20))     // top-left
        XCTAssertTrue(pts.contains(CGPoint(x: 110, y: 80))) // bottom-right corner present
    }

    func testEllipseIdealizedPointsAreClosedAndOnBounds() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        let pts = FittedShape.ellipse(in: rect).idealizedPoints()
        XCTAssertGreaterThanOrEqual(pts.count, 17)        // sampled ring
        XCTAssertEqual(pts.first, pts.last)               // closed
        let cx = 100.0, cy = 50.0, rx = 100.0, ry = 50.0
        for p in pts {                                    // each point lies on the ellipse
            let nx = (Double(p.x) - cx) / rx, ny = (Double(p.y) - cy) / ry
            XCTAssertEqual((nx * nx + ny * ny).squareRoot(), 1, accuracy: 0.0001)
        }
    }

    func testTriangleIdealizedPointsCloseTheLoop() {
        let verts = [CGPoint(x: 50, y: 0), CGPoint(x: 0, y: 100), CGPoint(x: 100, y: 100)]
        let pts = FittedShape.triangle(verts).idealizedPoints()
        XCTAssertEqual(pts.count, 4)
        XCTAssertEqual(Array(pts.prefix(3)), verts)
        XCTAssertEqual(pts.first, pts.last)
    }

    // MARK: - Densified stroke polyline (crisp re-stroke; guards against the "drop")

    func testRectangleStrokePolylineStaysOnEdgesAndIsDense() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 120)
        let pts = FittedShape.rectangle(rect).strokePolyline(maxSpacing: 4)
        // Every densified point sits on the rectangle outline (within rounding).
        for p in pts {
            let d = ShapeFitter.distanceToRectEdges(p, rect)
            XCTAssertLessThan(d, 0.001, "point \(p) drifted off the rectangle edge")
        }
        // No gap between consecutive points exceeds the spacing — a spline through
        // these cannot bulge into a teardrop.
        for i in 1..<pts.count {
            let gap = hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
            XCTAssertLessThanOrEqual(gap, 4.001, "gap \(gap) too large at \(i)")
        }
        // All four corners are represented (within one sample spacing).
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0),
                       CGPoint(x: 200, y: 120), CGPoint(x: 0, y: 120)] {
            XCTAssertTrue(pts.contains { hypot($0.x - corner.x, $0.y - corner.y) < 4.001 },
                          "missing corner \(corner)")
        }
        XCTAssertEqual(pts.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(pts.last, CGPoint(x: 0, y: 0))   // closed
    }

    func testTriangleStrokePolylineStaysOnEdges() {
        let verts = [CGPoint(x: 100, y: 0), CGPoint(x: 0, y: 180), CGPoint(x: 200, y: 180)]
        let closed = verts + [verts[0]]
        let pts = FittedShape.triangle(verts).strokePolyline(maxSpacing: 5)
        for p in pts {
            XCTAssertLessThan(ShapeFitter.distanceToPolygonEdges(p, closed), 0.001)
        }
        for i in 1..<pts.count {
            XCTAssertLessThanOrEqual(hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y), 5.001)
        }
    }

    func testLineStrokePolylineKeepsEndpoints() {
        let pts = FittedShape.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0))
            .strokePolyline(maxSpacing: 4)
        XCTAssertEqual(pts.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(pts.last, CGPoint(x: 100, y: 0))
        // Collinear and dense.
        for p in pts { XCTAssertEqual(p.y, 0, accuracy: 0.0001) }
        XCTAssertGreaterThanOrEqual(pts.count, 25)
    }

    func testEllipseStrokePolylineIsTheSmoothRing() {
        // Ellipses are already a dense smooth ring — densify passes them through.
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        let shape = FittedShape.ellipse(in: rect)
        XCTAssertEqual(shape.strokePolyline(), shape.idealizedPoints())
    }

    func testEquatable() {
        XCTAssertEqual(FittedShape.line(from: .zero, to: CGPoint(x: 1, y: 1)),
                       FittedShape.line(from: .zero, to: CGPoint(x: 1, y: 1)))
        XCTAssertNotEqual(FittedShape.line(from: .zero, to: CGPoint(x: 1, y: 1)),
                          FittedShape.rectangle(CGRect(x: 0, y: 0, width: 1, height: 1)))
    }
}
