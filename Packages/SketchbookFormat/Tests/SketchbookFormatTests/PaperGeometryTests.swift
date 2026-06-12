import XCTest
@testable import SketchbookFormat

final class PaperGeometryTests: XCTestCase {
    let a4 = CGSize(width: 595, height: 842)

    func testRuledLines() {
        let ys = PaperGeometry.ruledLineYs(in: a4)
        XCTAssertGreaterThan(ys.count, 20)
        XCTAssertEqual(ys.first!, PaperGeometry.topMargin)
        // Even spacing
        let deltas = zip(ys.dropFirst(), ys).map { $0 - $1 }
        XCTAssertTrue(deltas.allSatisfy { abs($0 - PaperGeometry.lineSpacing) < 0.001 })
        XCTAssertLessThanOrEqual(ys.last!, a4.height)
    }

    func testGridLines() {
        let (xs, ys) = PaperGeometry.gridLines(in: a4)
        XCTAssertEqual(xs.first!, 0)
        XCTAssertEqual(ys.first!, 0)
        XCTAssertEqual(xs.count, Int(a4.width / PaperGeometry.gridSpacing) + 1)
    }

    func testDotPositionsAlignToGrid() {
        let dots = PaperGeometry.dotPositions(in: a4)
        XCTAssertFalse(dots.isEmpty)
        XCTAssertTrue(dots.allSatisfy {
            $0.x.truncatingRemainder(dividingBy: PaperGeometry.gridSpacing) == 0 &&
            $0.y.truncatingRemainder(dividingBy: PaperGeometry.gridSpacing) == 0
        })
    }

    func testBlankHasNoLines() {
        XCTAssertTrue(PaperGeometry.ruledLineYs(in: .zero).isEmpty)
        let (xs, ys) = PaperGeometry.gridLines(in: .zero)
        XCTAssertTrue(xs.isEmpty)
        XCTAssertTrue(ys.isEmpty)
        XCTAssertTrue(PaperGeometry.dotPositions(in: .zero).isEmpty)
    }
}
