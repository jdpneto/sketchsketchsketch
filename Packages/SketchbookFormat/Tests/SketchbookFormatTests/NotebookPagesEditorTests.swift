import XCTest
@testable import SketchbookFormat

final class NotebookPagesEditorTests: XCTestCase {
    var tempDir: URL!
    var packageURL: URL!
    var store: PageDrawingStore!
    var manifest: NotebookManifest!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let paper = PaperSpec(template: .blank, size: .a4, orientation: .portrait)
        let pkg = try SketchbookPackage.create(in: tempDir, title: "Notes", paper: paper, cover: "gray")
        packageURL = pkg.url
        store = PageDrawingStore(packageURL: packageURL)
        manifest = pkg.manifest // starts with exactly one page (NotebookManifest.new)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func pageFileExists(_ id: UUID) -> Bool {
        let url = packageURL
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).drawing")
        return FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: - add (append)

    func testAppendPageAddsEntryAndCreatesFile() throws {
        XCTAssertEqual(manifest.pages.count, 1)
        let newID = try NotebookPagesEditor.addPage(to: &manifest, at: nil,
                                                    paperOverride: nil, store: store)
        XCTAssertEqual(manifest.pages.count, 2)
        XCTAssertEqual(manifest.pages.last?.id, newID)
        XCTAssertNil(manifest.pages.last?.paperOverride)
        XCTAssertTrue(pageFileExists(newID))
    }

    func testAddPageUsesProvidedID() throws {
        let id = UUID()
        let returned = try NotebookPagesEditor.addPage(to: &manifest, at: nil,
                                                       paperOverride: nil, store: store, id: id)
        XCTAssertEqual(returned, id)
        XCTAssertEqual(manifest.pages.last?.id, id)
    }

    func testAddPageStoresPaperOverride() throws {
        let override = PaperSpec(template: .grid, size: .letter, orientation: .landscape)
        let newID = try NotebookPagesEditor.addPage(to: &manifest, at: nil,
                                                    paperOverride: override, store: store)
        XCTAssertEqual(manifest.pages.last?.id, newID)
        XCTAssertEqual(manifest.pages.last?.paperOverride, override)
    }

    // MARK: - add (insert)

    func testInsertPageAtIndexZero() throws {
        let originalFirst = manifest.pages[0].id
        let newID = try NotebookPagesEditor.addPage(to: &manifest, at: 0,
                                                    paperOverride: nil, store: store)
        XCTAssertEqual(manifest.pages.count, 2)
        XCTAssertEqual(manifest.pages[0].id, newID)
        XCTAssertEqual(manifest.pages[1].id, originalFirst)
        XCTAssertTrue(pageFileExists(newID))
    }

    func testInsertPageAtMiddle() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        // pages now [a, b]; insert at 1 should land between them.
        let c = try NotebookPagesEditor.addPage(to: &manifest, at: 1, paperOverride: nil, store: store)
        XCTAssertEqual(manifest.pages.map(\.id), [a, c, b])
    }

    func testInsertAtCountAppends() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: manifest.pages.count,
                                                paperOverride: nil, store: store)
        XCTAssertEqual(manifest.pages.map(\.id), [a, b])
    }

    func testInsertAtBadIndexThrows() throws {
        XCTAssertThrowsError(try NotebookPagesEditor.addPage(to: &manifest, at: 5,
                                                             paperOverride: nil, store: store)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
        // Manifest must be untouched on failure.
        XCTAssertEqual(manifest.pages.count, 1)
    }

    func testInsertAtNegativeIndexThrows() throws {
        XCTAssertThrowsError(try NotebookPagesEditor.addPage(to: &manifest, at: -1,
                                                             paperOverride: nil, store: store)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
    }

    // MARK: - delete

    func testDeletePageRemovesEntryAndFile() throws {
        let extra = try NotebookPagesEditor.addPage(to: &manifest, at: nil,
                                                    paperOverride: nil, store: store)
        XCTAssertTrue(pageFileExists(extra))
        try NotebookPagesEditor.deletePage(from: &manifest, id: extra, store: store)
        XCTAssertEqual(manifest.pages.count, 1)
        XCTAssertFalse(manifest.pages.contains { $0.id == extra })
        XCTAssertFalse(pageFileExists(extra))
    }

    func testDeleteLastPageThrows() throws {
        let only = manifest.pages[0].id
        XCTAssertThrowsError(try NotebookPagesEditor.deletePage(from: &manifest, id: only,
                                                                store: store)) { error in
            XCTAssertEqual(error as? PagesError, .lastPage)
        }
        // The single page and its file must survive.
        XCTAssertEqual(manifest.pages.count, 1)
        XCTAssertTrue(pageFileExists(only))
    }

    func testDeleteUnknownIDThrows() throws {
        _ = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        XCTAssertThrowsError(try NotebookPagesEditor.deletePage(from: &manifest, id: UUID(),
                                                                store: store)) { error in
            XCTAssertEqual(error as? PagesError, .pageNotFound)
        }
        XCTAssertEqual(manifest.pages.count, 2)
    }

    // MARK: - move

    func testMovePageForward() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        let c = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        // [a, b, c] -> move 0 to 2 -> [b, c, a]
        try NotebookPagesEditor.movePage(in: &manifest, from: 0, to: 2)
        XCTAssertEqual(manifest.pages.map(\.id), [b, c, a])
    }

    func testMovePageBackward() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        let c = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        // [a, b, c] -> move 2 to 0 -> [c, a, b]
        try NotebookPagesEditor.movePage(in: &manifest, from: 2, to: 0)
        XCTAssertEqual(manifest.pages.map(\.id), [c, a, b])
    }

    func testMoveToSameIndexIsNoOp() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        try NotebookPagesEditor.movePage(in: &manifest, from: 1, to: 1)
        XCTAssertEqual(manifest.pages.map(\.id), [a, b])
    }

    func testMoveBadFromIndexThrows() throws {
        _ = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        XCTAssertThrowsError(try NotebookPagesEditor.movePage(in: &manifest, from: 5, to: 0)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
    }

    func testMoveBadToIndexThrows() throws {
        _ = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        XCTAssertThrowsError(try NotebookPagesEditor.movePage(in: &manifest, from: 0, to: 5)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
        // Order unchanged on failure.
        XCTAssertEqual(manifest.pages.count, 2)
    }

    func testMoveNegativeIndexThrows() throws {
        _ = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        XCTAssertThrowsError(try NotebookPagesEditor.movePage(in: &manifest, from: -1, to: 0)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
    }
}
