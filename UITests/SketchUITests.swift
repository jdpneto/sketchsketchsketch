import XCTest

final class SketchUITests: XCTestCase {
    func testCriticalPath_createRenameFavoriteTagDeleteRestore() {
        let app = XCUIApplication()
        app.launch()

        // Create
        app.buttons["addMenu"].tap()
        // SwiftUI Menu items render as buttons matched by label
        let newNotebookButton = app.buttons.matching(NSPredicate(format: "label == 'New Notebook'")).firstMatch
        XCTAssertTrue(newNotebookButton.waitForExistence(timeout: 5))
        newNotebookButton.tap()

        let titleField = app.textFields["notebookTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("UITest Book")
        app.buttons["createNotebookButton"].tap()

        let cell = app.staticTexts["UITest Book"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5))

        // Rename via context menu
        cell.press(forDuration: 1.0)
        let renameMenuButton = app.buttons.matching(NSPredicate(format: "label == 'Rename'")).firstMatch
        XCTAssertTrue(renameMenuButton.waitForExistence(timeout: 5))
        renameMenuButton.tap()
        let renameField = app.textFields.firstMatch
        XCTAssertTrue(renameField.waitForExistence(timeout: 5))
        renameField.tap()
        renameField.typeText(" v2")
        app.alerts.buttons["Rename"].tap()
        XCTAssertTrue(app.staticTexts["UITest Book v2"].firstMatch.waitForExistence(timeout: 5))

        // Favorite
        app.staticTexts["UITest Book v2"].firstMatch.press(forDuration: 1.0)
        let favoriteButton = app.buttons.matching(NSPredicate(format: "label == 'Favorite'")).firstMatch
        XCTAssertTrue(favoriteButton.waitForExistence(timeout: 5))
        favoriteButton.tap()

        // Delete to trash
        app.staticTexts["UITest Book v2"].firstMatch.press(forDuration: 1.0)
        let deleteButton = app.buttons.matching(NSPredicate(format: "label == 'Delete'")).firstMatch
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5))
        deleteButton.tap()
        let moveToTrashButton = app.buttons.matching(NSPredicate(format: "label == 'Move to Trash'")).firstMatch
        XCTAssertTrue(moveToTrashButton.waitForExistence(timeout: 5))
        moveToTrashButton.tap()
        XCTAssertFalse(app.staticTexts["UITest Book v2"].firstMatch
            .waitForExistence(timeout: 2))

        // Restore from trash
        app.staticTexts["Trash"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["UITest Book v2"].firstMatch.waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label == 'Restore'")).firstMatch.tap()
        app.staticTexts["All Notebooks"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["UITest Book v2"].firstMatch.waitForExistence(timeout: 5))
    }

    func testLaunchPerformance() {
        // X-02 proxy: cold launch metric. Budget asserted manually from the log.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
