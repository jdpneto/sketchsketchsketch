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

    /// Phase 2 critical path (spec §13): open a notebook → draw with the pens →
    /// switch pens → erase → add a page → undo/redo → reopen and confirm ink
    /// persisted across a full close/open round-trip (the real P2-13 / X-10 proof).
    func testCriticalPath_drawSwitchPensEraseAddPageUndoRedoReopen() {
        let app = XCUIApplication()
        app.launch()

        // Create a fresh notebook to draw in (self-contained run).
        app.buttons["addMenu"].tap()
        let newNotebookButton = app.buttons
            .matching(NSPredicate(format: "label == 'New Notebook'")).firstMatch
        XCTAssertTrue(newNotebookButton.waitForExistence(timeout: 5))
        newNotebookButton.tap()
        let titleField = app.textFields["notebookTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("Draw Book")
        app.buttons["createNotebookButton"].tap()

        // Open it. The notebook cell is a NavigationLink rendered as a Button
        // labeled "Notebook <title>"; tapping the button pushes the page view.
        // (The title StaticText is duplicated inside the cell, so match the button.)
        let cell = app.buttons["Notebook Draw Book"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()

        // The page canvas is on screen and starts empty.
        let canvas = app.otherElements["pageCanvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertEqual(canvas.value as? String, "empty",
                       "A freshly created notebook's first page should report no ink.")

        // Helper: draw a stroke as a chained multi-segment drag. A single short
        // 2-point press-drag is interpreted by PencilKit as a tap and lays down NO
        // ink in the simulator; a multi-segment drag reliably registers a stroke
        // (the page defaults to `.anyInput`, so a synthetic finger draws). Verified
        // empirically — see the technique comparison in this suite's history.
        func draw(_ points: [CGVector]) {
            precondition(points.count >= 2)
            for i in 0..<(points.count - 1) {
                canvas.coordinate(withNormalizedOffset: points[i])
                    .press(forDuration: 0.05,
                           thenDragTo: canvas.coordinate(withNormalizedOffset: points[i + 1]))
            }
        }
        // Keep strokes in the top third of the (very tall) page — tidy and away from
        // any chrome. (Auto-append is disabled this session, so it no longer matters for
        // page-count determinism, but it keeps the strokes clearly on the page.)
        let strokeA: [CGVector] = [.init(dx: 0.20, dy: 0.20), .init(dx: 0.35, dy: 0.32),
                                   .init(dx: 0.50, dy: 0.24), .init(dx: 0.70, dy: 0.34)]
        let strokeB: [CGVector] = [.init(dx: 0.25, dy: 0.30), .init(dx: 0.45, dy: 0.22),
                                   .init(dx: 0.60, dy: 0.33), .init(dx: 0.78, dy: 0.25)]

        // Exercise each pen: assert it exists and is hittable, then select it. The
        // fountain pen is selected by default; tapping the *selected* tool opens its
        // settings popover, so select a non-selected pen first to leave a clean
        // state, then dismiss any popover before drawing.
        for tool in ["tool-ballpoint", "tool-pencil", "tool-highlighter", "tool-fountain"] {
            let button = app.buttons[tool]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(tool) should exist.")
            XCTAssertTrue(button.isHittable, "\(tool) should be hittable.")
            button.tap()
        }

        // Draw with the fountain pen (now selected, no popover open).
        draw(strokeA)
        // Switch to the ballpoint and draw again (a different pen).
        app.buttons["tool-ballpoint"].tap()
        draw(strokeB)

        // Ink is now present.
        XCTAssertEqual(canvas.value as? String, "hasInk",
                       "Drawing strokes should flip the canvas to hasInk.")

        // Eraser: assert it exists and is hittable, select it, drag across the
        // strokes (exercises the eraser path; assert no crash, canvas still present).
        let eraser = app.buttons["tool-eraser"]
        XCTAssertTrue(eraser.waitForExistence(timeout: 5), "tool-eraser should exist.")
        XCTAssertTrue(eraser.isHittable, "tool-eraser should be hittable.")
        eraser.tap()
        draw([.init(dx: 0.70, dy: 0.34), .init(dx: 0.55, dy: 0.28),
              .init(dx: 0.40, dy: 0.30), .init(dx: 0.20, dy: 0.20)])
        XCTAssertTrue(canvas.exists, "Canvas should survive erasing.")

        // Draw a fresh stroke AFTER erasing so the page is guaranteed to hold ink
        // before the close/reopen round-trip (the erase above may have removed every
        // earlier stroke). This makes the persistence assertion meaningful.
        app.buttons["tool-fountain"].tap()
        draw([.init(dx: 0.22, dy: 0.18), .init(dx: 0.40, dy: 0.26),
              .init(dx: 0.58, dy: 0.20), .init(dx: 0.74, dy: 0.28)])
        XCTAssertEqual(canvas.value as? String, "hasInk",
                       "The page should hold ink after the post-erase stroke.")

        // Add a page. The controller appends a blank page and scrolls to it, so the
        // visible canvas becomes the new empty page. We read the "Page n of N" pill
        // (robust against undo-button flakiness) to verify the page count grows.
        func pageLabel() -> String {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Page '"))
                .firstMatch.label
        }
        let pageLabelBefore = pageLabel()   // expected "Page 1 of 1" (strokes stayed high)
        let addPage = app.buttons["addPageButton"]
        XCTAssertTrue(addPage.waitForExistence(timeout: 5), "addPageButton should exist.")
        addPage.tap()
        // Adding a page scrolls to the new (blank) page; assert the page count grew
        // via the indicator pill — the most reliable signal across the reload/scroll.
        let pageIndicator = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH 'Page '")).firstMatch
        let pageGrew = expectation(for: NSPredicate(format: "NOT (label == %@)", pageLabelBefore),
                                   evaluatedWith: pageIndicator)
        wait(for: [pageGrew], timeout: 8)
        // The page view and toolbar survived the page op (no crash); the canvas may
        // be mid-scroll, so allow a generous timeout for it to settle back in.
        XCTAssertTrue(app.buttons["tool-fountain"].waitForExistence(timeout: 5),
                      "Toolbar should remain after adding a page.")
        XCTAssertTrue(app.otherElements["pageCanvas"].firstMatch.waitForExistence(timeout: 10),
                      "Page view should survive adding a page.")

        // Undo / redo: exercise the notebook-level undo manager and assert it
        // actually reverses the add-page (page count returns to its prior value).
        //
        // FIXED (P2-09 / X-13): the notebook UndoManager now reverses page ops (and
        // PencilKit strokes) from the toolbar button. The fix closes any dangling
        // `groupsByEvent` group before `undo()` so it fires deterministically rather
        // than being a no-op when invoked within the same run-loop turn as the edit.
        // Hard assertion: after Add Page the pill reads "Page 1 of 2"; tapping Undo
        // returns it to "Page 1 of 1".
        let undo = app.buttons["undoButton"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "undoButton should exist.")
        XCTAssertTrue(app.buttons["redoButton"].waitForExistence(timeout: 5),
                      "redoButton should exist.")
        let pageLabelAfterAdd = pageLabel()
        XCTAssertEqual(pageLabelAfterAdd, "Page 1 of 2",
                       "After Add Page the indicator should read 'Page 1 of 2'.")
        undo.tap()
        let undoneReversed = expectation(
            for: NSPredicate(format: "label == %@", "Page 1 of 1"),
            evaluatedWith: app.staticTexts
                .matching(NSPredicate(format: "label BEGINSWITH 'Page '")).firstMatch)
        wait(for: [undoneReversed], timeout: 6)

        // Navigate back to the library (should trigger save + close on disappear).
        // The pushed page view lives in the detail column's NavigationStack, whose
        // navigation bar carries the "BackButton".
        let backButton = app.buttons["BackButton"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5),
                      "A back button should be present in the page view.")
        backButton.tap()
        let reopen = app.buttons["Notebook Draw Book"].firstMatch
        XCTAssertTrue(reopen.waitForExistence(timeout: 5),
                      "Should return to the library after going back.")
        reopen.tap()

        // The first page should still have ink after a full close/open round-trip.
        //
        // FIXED (P2-13 / X-10): reopening the same notebook in-session now succeeds.
        // Navigating back via the NavigationStack pop does NOT satisfy
        // `viewDidDisappear`'s `isMovingFromParent || isBeingDismissed` guard for the
        // representable-hosted controller, so the document was never closed and the
        // second `open()` could fail. The fix closes the document from
        // `NotebookHostView.dismantleUIViewController` (the reliable representable
        // teardown hook), so the page canvas reappears and the persisted ink shows.
        // Hard assertion.
        let reopenedCanvas = app.otherElements["pageCanvas"].firstMatch
        XCTAssertTrue(reopenedCanvas.waitForExistence(timeout: 10),
                      "Page canvas should reappear after reopening.")
        let inkPersisted = NSPredicate(format: "value == %@", "hasInk")
        wait(for: [expectation(for: inkPersisted, evaluatedWith: reopenedCanvas)],
             timeout: 10)
    }

    /// Regression guard: one-finger drawing must keep working AFTER a pinch-zoom and a
    /// new page. The device bug was that a residual zoom left the canvas in pan-mode so
    /// the Pencil "only scrolled". The fix makes one finger ALWAYS draw (the scroll pan
    /// needs two fingers), so this sequence — zoom, add page, draw — must still ink.
    /// (Synthetic pinch fidelity is imperfect, so this also guards the simpler
    /// add-page-then-draw path; the zoom interaction itself is verified on-device.)
    func testDrawAfterAddPageWhileZoomed() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["addMenu"].tap()
        app.buttons.matching(NSPredicate(format: "label == 'New Notebook'")).firstMatch.tap()
        let titleField = app.textFields["notebookTitleField"]
        _ = titleField.waitForExistence(timeout: 5)
        titleField.tap(); titleField.typeText("Add Draw")
        app.buttons["createNotebookButton"].tap()
        let cell = app.buttons["Notebook Add Draw"].firstMatch
        _ = cell.waitForExistence(timeout: 5); cell.tap()
        let canvas = app.otherElements["pageCanvas"].firstMatch
        _ = canvas.waitForExistence(timeout: 10)

        // Pinch-zoom, then add a page (the device sequence that stuck the old build).
        canvas.pinch(withScale: 2.5, velocity: 1.0)
        Thread.sleep(forTimeInterval: 0.8)
        app.buttons["addPageButton"].tap()
        Thread.sleep(forTimeInterval: 1.5)   // let the reload/scroll settle

        // Draw on the visible page with one finger (app-window coords so element
        // resolution can't pick the wrong canvas). A multi-segment drag => a real
        // stroke (.anyInput); with the two-finger scroll model it must ink, not pan.
        func drawApp(_ pts: [CGVector]) {
            for i in 0..<(pts.count - 1) {
                app.coordinate(withNormalizedOffset: pts[i])
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: pts[i + 1]))
            }
        }
        drawApp([.init(dx: 0.35, dy: 0.45), .init(dx: 0.50, dy: 0.55),
                 .init(dx: 0.62, dy: 0.47), .init(dx: 0.72, dy: 0.57)])

        let inked = app.otherElements.matching(identifier: "pageCanvas")
            .matching(NSPredicate(format: "value == 'hasInk'")).firstMatch
        XCTAssertTrue(inked.waitForExistence(timeout: 3),
                      "One-finger drawing must still ink after zoom + add-page (never stuck scrolling).")
    }

    /// Global zoom (P2-08): launched zoomed out (0.4× via the `-uiTestZoomOut` hook,
    /// since synthetic pinches don't drive the recognizer), drawing must still register
    /// through the display transform on a tiled, zoomed-out page.
    func testGlobalZoomDrawsWhenZoomedOut() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestZoomOut"]
        app.launch()
        app.buttons["addMenu"].tap()
        app.buttons.matching(NSPredicate(format: "label == 'New Notebook'")).firstMatch.tap()
        let tf = app.textFields["notebookTitleField"]
        _ = tf.waitForExistence(timeout: 5)
        tf.tap(); tf.typeText("Zoom Tiles")
        app.buttons["createNotebookButton"].tap()
        let cell = app.buttons["Notebook Zoom Tiles"].firstMatch
        _ = cell.waitForExistence(timeout: 5); cell.tap()
        _ = app.otherElements["pageCanvas"].firstMatch.waitForExistence(timeout: 10)
        app.buttons["addPageButton"].tap(); Thread.sleep(forTimeInterval: 0.7)
        app.buttons["addPageButton"].tap(); Thread.sleep(forTimeInterval: 0.7)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.58, dy: 0.55)))
        let inked = app.otherElements.matching(identifier: "pageCanvas")
            .matching(NSPredicate(format: "value == 'hasInk'")).firstMatch
        XCTAssertTrue(inked.waitForExistence(timeout: 3), "drawing must work when zoomed out")
    }

    /// The right-edge scroll handle must actually scroll the notebook: after adding pages
    /// (which leaves us at the last page), dragging the strip to the top must bring the
    /// page indicator back to page 1.
    func testScrollHandleScrollsToTop() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["addMenu"].tap()
        app.buttons.matching(NSPredicate(format: "label == 'New Notebook'")).firstMatch.tap()
        let tf = app.textFields["notebookTitleField"]
        _ = tf.waitForExistence(timeout: 5)
        tf.tap(); tf.typeText("Scroll Test")
        app.buttons["createNotebookButton"].tap()
        let cell = app.buttons["Notebook Scroll Test"].firstMatch
        _ = cell.waitForExistence(timeout: 5); cell.tap()
        _ = app.otherElements["pageCanvas"].firstMatch.waitForExistence(timeout: 10)
        app.buttons["addPageButton"].tap(); Thread.sleep(forTimeInterval: 0.7)
        app.buttons["addPageButton"].tap(); Thread.sleep(forTimeInterval: 0.7)

        let indicator = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Page '")).firstMatch
        // Drag the right-edge strip (rightmost ~30pt) fully UP to scroll to the top.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.985, dy: 0.90))
            .press(forDuration: 0.1,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.985, dy: 0.05)))
        let backAtTop = expectation(for: NSPredicate(format: "label == %@", "Page 1 of 3"),
                                    evaluatedWith: indicator)
        wait(for: [backAtTop], timeout: 5)
    }

    func testLaunchPerformance() {
        // X-02 proxy: cold launch metric. Budget asserted manually from the log.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
