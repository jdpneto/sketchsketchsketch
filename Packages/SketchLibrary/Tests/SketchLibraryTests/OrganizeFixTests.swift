import XCTest
import SwiftData
@testable import SketchLibrary
import SketchbookFormat

@MainActor
final class OrganizeFixTests: XCTestCase {
    var root: URL!
    var store: LibraryStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testRenameFolderToSameNameIsNoOp() async throws {
        _ = try await store.createFolder(named: "Work", in: "")
        let newPath = try await store.renameFolder(path: "Work", to: "Work")
        XCTAssertEqual(newPath, "Work")
        let folders = try await store.folders(in: "")
        XCTAssertEqual(folders.map(\.name), ["Work"])
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("Library/Work").path))
    }

    func testMoveFolderToCurrentParentIsNoOp() async throws {
        _ = try await store.createFolder(named: "A", in: "")
        try await store.moveFolder(path: "A", toFolder: "")
        let folders = try await store.folders(in: "")
        XCTAssertEqual(folders.map(\.name), ["A"])
    }

    func testRenameNotebookToSameTitleDoesNotTouchModifiedAt() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: LibraryStoreTests.defaultPaper, cover: "red")
        let before = try await store.notebooks(in: "")
        try await store.renameNotebook(id: nb.id, to: "N")
        let after = try await store.notebooks(in: "")
        XCTAssertEqual(after.first?.modifiedAt, before.first?.modifiedAt)
        let pkgURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        let manifest = try SketchbookPackage.open(at: pkgURL).manifest
        XCTAssertEqual(manifest.title, "N")
    }
}
