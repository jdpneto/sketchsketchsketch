import XCTest
import CoreGraphics
@testable import SketchCanvas

final class ShapeFitterTests: XCTestCase {
    let fitter = ShapeFitter()

    func testNoisyStraightSegmentFitsLine() {
        guard case let .line(from, to)? = fitter.fit(points: TestStrokes.noisyLine) else {
            return XCTFail("expected a line")
        }
        // Endpoints projected onto the fitted axis: ~ (0,0) and (200,0).
        XCTAssertEqual(from.x, 0, accuracy: 4)
        XCTAssertEqual(from.y, 0, accuracy: 4)
        XCTAssertEqual(to.x, 200, accuracy: 4)
        XCTAssertEqual(to.y, 0, accuracy: 4)
    }

    func testVerticalSegmentFitsLine() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 2, y: 50), CGPoint(x: -1, y: 100),
                   CGPoint(x: 1, y: 150), CGPoint(x: 0, y: 200)]
        guard case let .line(from, to)? = fitter.fit(points: pts) else {
            return XCTFail("expected a line")
        }
        XCTAssertEqual(from.x, 0, accuracy: 3)
        XCTAssertEqual(to.x, 0, accuracy: 3)
        XCTAssertEqual(abs(to.y - from.y), 200, accuracy: 4)
    }

    func testTinyStrokeIsRejected() {
        // Below minPathLength (40) — not worth snapping.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 1), CGPoint(x: 10, y: 0)]
        XCTAssertNil(fitter.fit(points: pts))
    }

    func testEmptyAndSinglePointReturnNil() {
        XCTAssertNil(fitter.fit(points: []))
        XCTAssertNil(fitter.fit(points: [CGPoint(x: 1, y: 1)]))
    }

    // MARK: - Rectangle

    func testJitteredSquareFitsRectangle() {
        guard case let .rectangle(rect)? = fitter.fit(points: TestStrokes.jitteredSquare) else {
            return XCTFail("expected a rectangle")
        }
        XCTAssertEqual(rect.minX, 0, accuracy: 6)
        XCTAssertEqual(rect.minY, 0, accuracy: 6)
        XCTAssertEqual(rect.width, 200, accuracy: 8)
        XCTAssertEqual(rect.height, 200, accuracy: 8)
    }

    func testOpenStrokeNeverBecomesRectangle() {
        // The noisy line is open — it must classify as a line, never a rectangle.
        if case .rectangle? = fitter.fit(points: TestStrokes.noisyLine) {
            XCTFail("an open stroke must not snap to a rectangle")
        }
    }

    func testWideRectangleFitsRectangle() {
        // A non-square rectangle (300 x 120) must keep its real aspect ratio.
        var pts: [CGPoint] = []
        let w: CGFloat = 300, h: CGFloat = 120
        let perEdge = 10
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0),
                       CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]
        for e in 0..<4 {
            let a = corners[e], b = corners[(e + 1) % 4]
            for k in 0..<perEdge {
                let t = CGFloat(k) / CGFloat(perEdge)
                pts.append(CGPoint(x: a.x + (b.x - a.x) * t + TestStrokes.jit[(e * perEdge + k) % 24] * 0.4,
                                   y: a.y + (b.y - a.y) * t + TestStrokes.jit[(e * perEdge + k + 7) % 24] * 0.4))
            }
        }
        pts.append(pts[0])
        guard case let .rectangle(rect)? = fitter.fit(points: pts) else {
            return XCTFail("expected a rectangle")
        }
        XCTAssertEqual(rect.width, 300, accuracy: 10)
        XCTAssertEqual(rect.height, 120, accuracy: 10)
    }

    // MARK: - Ellipse

    func testJitteredCircleFitsEllipse() {
        guard case let .ellipse(rect)? = fitter.fit(points: TestStrokes.jitteredCircle) else {
            return XCTFail("expected an ellipse")
        }
        XCTAssertEqual(rect.midX, 100, accuracy: 6)
        XCTAssertEqual(rect.midY, 100, accuracy: 6)
        XCTAssertEqual(rect.width, 200, accuracy: 12)
        XCTAssertEqual(rect.height, 200, accuracy: 12)
    }

    func testSquareDoesNotFitEllipse() {
        // A 4-corner square's ellipse residual loses to its rectangle residual.
        if case .ellipse? = fitter.fit(points: TestStrokes.jitteredSquare) {
            XCTFail("square must not snap to an ellipse")
        }
    }

    func testTriangleDoesNotFitEllipse() {
        // A triangle hugs its three edges far better than the inscribed ellipse.
        if case .ellipse? = fitter.fit(points: TestStrokes.jitteredTriangle) {
            XCTFail("a triangle must not snap to an ellipse")
        }
    }

    func testWideOvalFitsEllipse() {
        // A non-circular oval (rx 120, ry 60) must classify as an ellipse, not a rect.
        var pts: [CGPoint] = []
        for i in 0..<32 {
            let a = CGFloat(i) / 32.0 * 2 * .pi
            pts.append(CGPoint(x: 130 + 120 * cos(a) + TestStrokes.jit[i % 24] * 0.3,
                               y: 80 + 60 * sin(a) + TestStrokes.jit[(i + 5) % 24] * 0.3))
        }
        pts.append(pts[0])
        guard case let .ellipse(rect)? = fitter.fit(points: pts) else {
            return XCTFail("expected an ellipse")
        }
        XCTAssertEqual(rect.width, 240, accuracy: 16)
        XCTAssertEqual(rect.height, 120, accuracy: 16)
    }

    // MARK: - Triangle

    func testJitteredTriangleFitsTriangle() {
        guard case let .triangle(verts)? = fitter.fit(points: TestStrokes.jitteredTriangle) else {
            return XCTFail("expected a triangle")
        }
        XCTAssertEqual(verts.count, 3)
        // The three recovered vertices are near the apex and the two base corners.
        func near(_ target: CGPoint) -> Bool {
            verts.contains { hypot($0.x - target.x, $0.y - target.y) < 18 }
        }
        XCTAssertTrue(near(CGPoint(x: 100, y: 0)))    // apex
        XCTAssertTrue(near(CGPoint(x: 0, y: 180)))    // bottom-left
        XCTAssertTrue(near(CGPoint(x: 200, y: 180)))  // bottom-right
    }

    func testSquareDoesNotFitTriangle() {
        // A four-corner square hugs its rectangle, not any three-corner triangle.
        if case .triangle? = fitter.fit(points: TestStrokes.jitteredSquare) {
            XCTFail("a square must not snap to a triangle")
        }
    }

    func testScaleneTriangleFitsTriangle() {
        // An off-center, non-isoceles triangle must still recover three vertices.
        let verts = [CGPoint(x: 30, y: 10), CGPoint(x: 250, y: 60), CGPoint(x: 90, y: 220)]
        var pts: [CGPoint] = []
        for e in 0..<3 {
            let a = verts[e], b = verts[(e + 1) % 3]
            for k in 0..<10 {
                let t = CGFloat(k) / 10.0
                pts.append(CGPoint(x: a.x + (b.x - a.x) * t + TestStrokes.jit[(e * 10 + k) % 24] * 0.4,
                                   y: a.y + (b.y - a.y) * t + TestStrokes.jit[(e * 10 + k + 9) % 24] * 0.4))
            }
        }
        pts.append(pts[0])
        guard case let .triangle(recovered)? = fitter.fit(points: pts) else {
            return XCTFail("expected a triangle")
        }
        XCTAssertEqual(recovered.count, 3)
        func near(_ target: CGPoint) -> Bool {
            recovered.contains { hypot($0.x - target.x, $0.y - target.y) < 24 }
        }
        for v in verts { XCTAssertTrue(near(v), "missing vertex near \(v)") }
    }

    // MARK: - Arrow

    func testArrowFitsArrow() {
        guard case let .arrow(from, to)? = fitter.fit(points: TestStrokes.arrow) else {
            return XCTFail("expected an arrow")
        }
        XCTAssertEqual(from.x, 0, accuracy: 8)
        XCTAssertEqual(from.y, 0, accuracy: 8)
        // The tip lands at the shaft end nearest the head. Resampling places the
        // split slightly inside the head, so the projected tip is ~189–200 in x.
        XCTAssertGreaterThan(to.x, 180)          // clearly past the shaft midpoint, near the head
        XCTAssertEqual(to.y, 0, accuracy: 8)
        XCTAssertGreaterThan(to.x, from.x)       // points from tail toward the head
    }

    func testPlainLineNeverBecomesArrow() {
        // The noisy line has no deviating head — it must classify as .line, not .arrow.
        if case .arrow? = fitter.fit(points: TestStrokes.noisyLine) {
            XCTFail("a plain line must not snap to an arrow")
        }
        guard case .line? = fitter.fit(points: TestStrokes.noisyLine) else {
            return XCTFail("expected a line")
        }
    }

    func testScribbleReturnsNil() {
        // Chaotic open stroke: not a clean line, not closed, no arrow head => no snap.
        XCTAssertNil(fitter.fit(points: TestStrokes.scribble))
    }

    func testArrowCandidateRejectsClosedShape() {
        XCTAssertNil(fitter.arrowCandidate(TestStrokes.jitteredSquare))
    }
}
