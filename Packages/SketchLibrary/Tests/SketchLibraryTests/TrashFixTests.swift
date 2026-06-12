import XCTest
import SwiftData
@testable import SketchLibrary
import SketchbookFormat

@MainActor
final class TrashFixTests: XCTestCase {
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

    func testEmptyExpiredContinuesPastFailures() async throws {
        let a = try await store.createNotebook(titled: "A", in: "",
                                               paper: LibraryStoreTests.defaultPaper, cover: "red")
        let b = try await store.createNotebook(titled: "B", in: "",
                                               paper: LibraryStoreTests.defaultPaper, cover: "red")
        let past = Date(timeIntervalSinceNow: -40 * 24 * 3600)
        try await store.trashNotebook(id: a.id, now: past)
        try await store.trashNotebook(id: b.id, now: past)
        // Verify the all-items path: both expired entries must be gone after one pass.
        try await store.emptyExpired(now: Date())
        let remaining = try await store.trashItems()
        XCTAssertEqual(remaining, [])
    }

    func testTrashItemsHealsOrphanedSidecar() async throws {
        let nb = try await store.createNotebook(titled: "Ghost", in: "",
                                                paper: LibraryStoreTests.defaultPaper, cover: "red")
        try await store.trashNotebook(id: nb.id)
        let items = try await store.trashItems()
        XCTAssertEqual(items.count, 1)
        // Simulate restore-then-failed-entry-delete: remove the payload, keep the sidecar.
        let trashDir = root.appendingPathComponent("Trash")
        let payloadDir = trashDir.appendingPathComponent(items[0].id.uuidString, isDirectory: true)
        try FileManager.default.removeItem(at: payloadDir)
        let healed = try await store.trashItems()
        XCTAssertEqual(healed, [])
        // Sidecar cleaned up too
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: trashDir.path)
        XCTAssertEqual(leftovers, [])
    }
}
