import XCTest

final class SketchUITests: XCTestCase {
    func testAppLaunches() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Library"].waitForExistence(timeout: 5))
    }
}
