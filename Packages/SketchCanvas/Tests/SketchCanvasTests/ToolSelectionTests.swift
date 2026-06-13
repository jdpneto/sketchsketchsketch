import XCTest
@testable import SketchCanvas

final class ToolSelectionTests: XCTestCase {
    func testEraserModeCasesAndRawValues() {
        XCTAssertEqual(EraserMode.allCases, [.stroke, .pixel])
        XCTAssertEqual(EraserMode.stroke.rawValue, "stroke")
        XCTAssertEqual(EraserMode.pixel.rawValue, "pixel")
    }

    func testEraserModeCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(EraserMode.pixel)
        XCTAssertEqual(try JSONDecoder().decode(EraserMode.self, from: data), .pixel)
    }

    func testToolSelectionEquality() {
        XCTAssertEqual(ToolSelection.pen(.fountain), ToolSelection.pen(.fountain))
        XCTAssertNotEqual(ToolSelection.pen(.fountain), ToolSelection.pen(.ballpoint))
        XCTAssertNotEqual(ToolSelection.pen(.fountain), ToolSelection.eraser)
        XCTAssertEqual(ToolSelection.eraser, ToolSelection.eraser)
    }

    func testToolSelectionPenCodableRoundTrip() throws {
        let sel = ToolSelection.pen(.highlighter)
        let decoded = try JSONDecoder().decode(ToolSelection.self,
                                               from: try JSONEncoder().encode(sel))
        XCTAssertEqual(decoded, sel)
    }

    func testToolSelectionEraserCodableRoundTrip() throws {
        let sel = ToolSelection.eraser
        let decoded = try JSONDecoder().decode(ToolSelection.self,
                                               from: try JSONEncoder().encode(sel))
        XCTAssertEqual(decoded, sel)
    }
}
