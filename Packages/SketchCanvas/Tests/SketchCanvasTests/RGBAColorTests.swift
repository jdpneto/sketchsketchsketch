import XCTest
@testable import SketchCanvas

final class RGBAColorTests: XCTestCase {
    func testDefaultAlphaIsOne() {
        let c = RGBAColor(red: 0.2, green: 0.4, blue: 0.6)
        XCTAssertEqual(c.red, 0.2)
        XCTAssertEqual(c.green, 0.4)
        XCTAssertEqual(c.blue, 0.6)
        XCTAssertEqual(c.alpha, 1.0)
    }

    func testBlack() {
        XCTAssertEqual(RGBAColor.black, RGBAColor(red: 0, green: 0, blue: 0, alpha: 1))
    }

    func testWithAlpha() {
        let yellow = RGBAColor(red: 1, green: 1, blue: 0, alpha: 1)
        let faded = yellow.withAlpha(0.3)
        XCTAssertEqual(faded, RGBAColor(red: 1, green: 1, blue: 0, alpha: 0.3))
    }

    func testEquatable() {
        let a = RGBAColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.5)
        let b = RGBAColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.5)
        let c = RGBAColor(red: 0.1, green: 0.5, blue: 0.5, alpha: 0.5)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    func testCodableRoundTrip() throws {
        let c = RGBAColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.4)
        let data = try JSONEncoder().encode(c)
        let decoded = try JSONDecoder().decode(RGBAColor.self, from: data)
        XCTAssertEqual(c, decoded)
    }
}
