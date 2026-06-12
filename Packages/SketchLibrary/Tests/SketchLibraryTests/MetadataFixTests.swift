import XCTest
import SwiftData
@testable import SketchLibrary
import SketchbookFormat

@MainActor
final class MetadataFixTests: XCTestCase {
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

    func testRenameTagPreservesInsertionOrder() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: LibraryStoreTests.defaultPaper, cover: "red")
        try await store.setTags(id: nb.id, tags: ["zebra", "apple", "mango"])
        try await store.renameTag("apple", to: "apricot")
        let listed = try await store.notebooks(in: "")
        XCTAssertEqual(listed.first?.tags, ["zebra", "apricot", "mango"])
        let pkgURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        let manifest = try SketchbookPackage.open(at: pkgURL).manifest
        XCTAssertEqual(manifest.tags, ["zebra", "apricot", "mango"])
    }

    func testRenameTagDoesNotRewriteUnaffectedNotebooks() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: LibraryStoreTests.defaultPaper, cover: "red")
        try await store.setTags(id: nb.id, tags: ["zebra", "apple"])   // non-alphabetical order
        let pkgURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        let beforeData = try Data(contentsOf: pkgURL.appendingPathComponent("manifest.json"))
        try await store.renameTag("nonexistent", to: "whatever")
        let afterData = try Data(contentsOf: pkgURL.appendingPathComponent("manifest.json"))
        XCTAssertEqual(beforeData, afterData)   // untouched bytes — no spurious rewrite
    }

    func testRenameTagMergeStillDeduplicates() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: LibraryStoreTests.defaultPaper, cover: "red")
        try await store.setTags(id: nb.id, tags: ["exam", "lecture"])
        try await store.renameTag("exam", to: "lecture")
        let listed = try await store.notebooks(in: "")
        XCTAssertEqual(listed.first?.tags, ["lecture"])
    }
}
