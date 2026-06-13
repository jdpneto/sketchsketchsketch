import XCTest
@testable import SketchCanvas

final class SketchCanvasVersionTests: XCTestCase {
    func testToolSettingsVersionIsOne() {
        XCTAssertEqual(SketchCanvas.toolSettingsVersion, 1)
    }
}
