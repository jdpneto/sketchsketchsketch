import XCTest

final class SketchUITests: XCTestCase {
    func testAppLaunches() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Sketch Sketch Sketch"].waitForExistence(timeout: 5))
    }
}
