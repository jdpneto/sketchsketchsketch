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

    func testInSyncReconcileDoesNotRebuild() async throws {
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        let nb = try await store.createNotebook(titled: "Original", in: "",
                                                paper: LibraryStoreTests.defaultPaper, cover: "red")
        // Externally edit the manifest CONTENT (same UUID, same location) — structural sets unchanged.
        let pkgURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        var pkg = try SketchbookPackage.open(at: pkgURL)
        pkg.manifest.title = "Externally Edited"
        try pkg.writeManifest(touch: false)

        try await store.reconcile()
        // No rebuild ran, so the index still holds the old title (content drift is out of scope).
        let listed = try await store.notebooks(in: "")
        XCTAssertEqual(listed.first?.title, "Original")
    }

    func testDamagedPackageDoesNotForcePermanentRebuild() async throws {
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        _ = try await store.createNotebook(titled: "Good", in: "",
                                           paper: LibraryStoreTests.defaultPaper, cover: "red")
        let bad = try SketchbookPackage.create(in: root.appendingPathComponent("Library"),
                                               title: "Bad", paper: LibraryStoreTests.defaultPaper,
                                               cover: "red")
        try Data("garbage".utf8).write(to: bad.url.appendingPathComponent("manifest.json"))
        try await store.reconcile()   // rebuild happens; Bad quarantined
        let damagedOnce = await store.damagedPackages()
        XCTAssertEqual(damagedOnce.count, 1)

        // Mark the index state, then reconcile again: must be a NO-OP (no rebuild) —
        // verify via the same external-edit trick on the good notebook.
        let goodInfoList = try await store.notebooks(in: "")
        let goodID = goodInfoList[0].id
        let goodURL = root.appendingPathComponent("Library/\(goodID.uuidString).sketchbook")
        var goodPkg = try SketchbookPackage.open(at: goodURL)
        goodPkg.manifest.title = "Edited"
        try goodPkg.writeManifest(touch: false)
        try await store.reconcile()
        let after = try await store.notebooks(in: "")
        XCTAssertEqual(after.first?.title, "Good")   // no rebuild ran
    }

    func testRepairedPackageLeavesDamagedListOnReconcile() async throws {
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        let bad = try SketchbookPackage.create(in: root.appendingPathComponent("Library"),
                                               title: "Fixable", paper: LibraryStoreTests.defaultPaper,
                                               cover: "red")
        let goodManifestData = try bad.manifest.encoded()   // keep a valid copy
        try Data("garbage".utf8).write(to: bad.url.appendingPathComponent("manifest.json"))
        try await store.reconcile()
        let damagedBefore = await store.damagedPackages()
        XCTAssertEqual(damagedBefore.count, 1)

        // Repair on disk, reconcile again → revalidation triggers rebuild → indexed, list cleared.
        try goodManifestData.write(to: bad.url.appendingPathComponent("manifest.json"))
        try await store.reconcile()
        let damagedAfter = await store.damagedPackages()
        XCTAssertEqual(damagedAfter, [])
        let listed = try await store.notebooks(in: "")
        XCTAssertEqual(listed.map(\.title), ["Fixable"])
    }

    func testFolderNamedLikePackageExtensionIsRejected() async throws {
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        do {
            _ = try await store.createFolder(named: "homework.sketchbook", in: "")
            XCTFail("expected invalidName")
        } catch let error as LibraryError {
            guard case .invalidName = error else { return XCTFail("wrong error \(error)") }
        }
    }

    func testPreexistingFolderWithPackageExtensionSurvivesRebuild() async throws {
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        // Simulate a folder that slipped in before the guard existed (e.g. from an older version).
        let dir = root.appendingPathComponent("Library/notes.sketchbook/inner", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = try SketchbookPackage.create(in: dir, title: "Hidden",
                                         paper: LibraryStoreTests.defaultPaper, cover: "red")
        try await store.reconcile()
        let folders = try await store.folders(in: "")
        XCTAssertEqual(folders.map(\.name), ["notes.sketchbook"])
        let inner = try await store.notebooks(in: "notes.sketchbook/inner")
        XCTAssertEqual(inner.map(\.title), ["Hidden"])
        let damaged = await store.damagedPackages()
        XCTAssertEqual(damaged, [])
    }
}
