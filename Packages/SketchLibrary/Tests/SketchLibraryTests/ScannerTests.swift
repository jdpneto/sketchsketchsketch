import XCTest
import SwiftData
@testable import SketchLibrary
import SketchbookFormat

@MainActor
final class ScannerTests: XCTestCase {
    var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testRebuildEqualsIncrementallyBuiltIndex() async throws {
        // Build a library through the normal API…
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        _ = try await store.createFolder(named: "Uni", in: "")
        _ = try await store.createFolder(named: "Calc", in: "Uni")
        let nb = try await store.createNotebook(titled: "N", in: "Uni/Calc",
                                                paper: LibraryStoreTests.defaultPaper, cover: "red")
        try await store.setTags(id: nb.id, tags: ["exam"])
        try await store.setNotebookFavorite(id: nb.id, true)

        // …then point a brand-new store (fresh in-memory index) at the same disk.
        let fresh = try LibraryStoreTests.makeStore(root: root)
        try await fresh.bootstrap()  // empty index + files on disk = rebuild

        let rootFolders = try await fresh.folders(in: "")
        XCTAssertEqual(rootFolders.map(\.path), ["Uni"])
        let subFolders = try await fresh.folders(in: "Uni")
        XCTAssertEqual(subFolders.map(\.path), ["Uni/Calc"])
        let rebuilt = try await fresh.notebooks(in: "Uni/Calc")
        XCTAssertEqual(rebuilt.map(\.id), [nb.id])
        XCTAssertEqual(rebuilt[0].tags, ["exam"])
        XCTAssertTrue(rebuilt[0].favorite)
    }

    func testDriftDetectionTriggersReconcile() async throws {
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        _ = try await store.createNotebook(titled: "Mine", in: "",
                                           paper: LibraryStoreTests.defaultPaper, cover: "red")
        // Simulate external mutation: drop a package onto disk behind the index's back.
        _ = try SketchbookPackage.create(in: root.appendingPathComponent("Library"),
                                         title: "Alien", paper: LibraryStoreTests.defaultPaper,
                                         cover: "blue")
        try await store.reconcile()
        let titles = try await store.notebooks(in: "").map(\.title).sorted()
        XCTAssertEqual(titles, ["Alien", "Mine"])
    }

    func testCorruptManifestSurfacesAsNeedsRepair() async throws {
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        let pkg = try SketchbookPackage.create(in: root.appendingPathComponent("Library"),
                                               title: "OK", paper: LibraryStoreTests.defaultPaper,
                                               cover: "red")
        try Data("garbage".utf8).write(to: pkg.url.appendingPathComponent("manifest.json"))
        try await store.reconcile()
        let indexed = try await store.notebooks(in: "")
        XCTAssertEqual(indexed, [])                       // not silently indexed…
        let damaged = await store.damagedPackages()       // (non-throwing)
        XCTAssertEqual(damaged.count, 1)                  // …but surfaced (spec §6)
    }
}
