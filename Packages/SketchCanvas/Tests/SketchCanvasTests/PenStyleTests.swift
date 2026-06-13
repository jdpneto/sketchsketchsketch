import XCTest
@testable import SketchCanvas

final class PenStyleTests: XCTestCase {
    func testAllCasesAndRawValues() {
        XCTAssertEqual(PenStyle.allCases, [.fountain, .ballpoint, .pencil, .highlighter])
        XCTAssertEqual(PenStyle.fountain.rawValue, "fountain")
        XCTAssertEqual(PenStyle.highlighter.rawValue, "highlighter")
    }

    func testDefaultWidths() {
        XCTAssertEqual(PenStyle.fountain.defaultWidth, 3)
        XCTAssertEqual(PenStyle.ballpoint.defaultWidth, 2)
        XCTAssertEqual(PenStyle.pencil.defaultWidth, 3)
        XCTAssertEqual(PenStyle.highlighter.defaultWidth, 18)
    }

    func testPensDefaultToBlack() {
        XCTAssertEqual(PenStyle.fountain.defaultColor, .black)
        XCTAssertEqual(PenStyle.ballpoint.defaultColor, .black)
        XCTAssertEqual(PenStyle.pencil.defaultColor, .black)
    }

    func testHighlighterDefaultsToTranslucentYellow() {
        let c = PenStyle.highlighter.defaultColor
        XCTAssertEqual(c, RGBAColor(red: 1, green: 0.9, blue: 0, alpha: 0.3))
    }

    func testDefaultsToTranslucentOnlyForHighlighter() {
        XCTAssertFalse(PenStyle.fountain.defaultsToTranslucent)
        XCTAssertFalse(PenStyle.ballpoint.defaultsToTranslucent)
        XCTAssertFalse(PenStyle.pencil.defaultsToTranslucent)
        XCTAssertTrue(PenStyle.highlighter.defaultsToTranslucent)
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(PenStyle.ballpoint)
        XCTAssertEqual(try JSONDecoder().decode(PenStyle.self, from: data), .ballpoint)
    }
}
