import XCTest
import SwiftData
@testable import SketchLibrary
import SketchbookFormat

@MainActor
final class LibraryStoreTests: XCTestCase {
    var root: URL!
    var store: LibraryStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = try Self.makeStore(root: root)
        try await store.bootstrap()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    static func makeStore(root: URL) throws -> LibraryStore {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: NotebookRecord.self, FolderRecord.self,
                                           configurations: config)
        return LibraryStore(rootURL: root, modelContainer: container)
    }

    static let defaultPaper = PaperSpec(template: .ruled, size: .a4, orientation: .portrait)

    func testBootstrapCreatesDirectories() throws {
        for sub in ["Library", "Trash", "Templates"] {
            var isDir: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: root.appendingPathComponent(sub).path, isDirectory: &isDir))
            XCTAssertTrue(isDir.boolValue)
        }
    }

    func testCreateFolderAndNotebook() async throws {
        let folder = try await store.createFolder(named: "University", in: "")
        XCTAssertEqual(folder.path, "University")
        let nb = try await store.createNotebook(titled: "Calc", in: "University",
                                                paper: Self.defaultPaper, cover: "red")
        XCTAssertEqual(nb.title, "Calc")
        XCTAssertEqual(nb.folderPath, "University")
        // Truth on disk
        let pkgURL = root.appendingPathComponent("Library/University/\(nb.id.uuidString).sketchbook")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pkgURL.path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("Library/University/.folder.json").path))
        // Index reflects it
        let listed = try await store.notebooks(in: "University")
        XCTAssertEqual(listed.map(\.id), [nb.id])
        let folders = try await store.folders(in: "")
        XCTAssertEqual(folders.map(\.name), ["University"])
    }

    func testCreateFolderNameCollisionGetsSuffix() async throws {
        _ = try await store.createFolder(named: "Work", in: "")
        let second = try await store.createFolder(named: "Work", in: "")
        XCTAssertEqual(second.name, "Work 2")
    }

    func testCreateFolderRejectsInvalidNames() async throws {
        for bad in ["   ", ".", "..", " .. "] {
            do {
                _ = try await store.createFolder(named: bad, in: "")
                XCTFail("expected invalidName for \(bad)")
            } catch let error as LibraryError {
                guard case .invalidName = error else {
                    return XCTFail("wrong error \(error) for \(bad)")
                }
            }
        }
    }

    func testCreateNotebookInMissingFolderThrows() async throws {
        do {
            _ = try await store.createNotebook(titled: "N", in: "DoesNotExist",
                                               paper: Self.defaultPaper, cover: "red")
            XCTFail("expected folderNotFound")
        } catch let error as LibraryError {
            guard case .folderNotFound = error else { return XCTFail("wrong error \(error)") }
        }
    }

    func testNestedFolderCreate() async throws {
        _ = try await store.createFolder(named: "University", in: "")
        let nested = try await store.createFolder(named: "Calc", in: "University")
        XCTAssertEqual(nested.path, "University/Calc")
        let children = try await store.folders(in: "University")
        XCTAssertEqual(children.map(\.path), ["University/Calc"])
    }

    func testRenameNotebookOnlyTouchesManifest() async throws {
        let nb = try await store.createNotebook(titled: "Old", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.renameNotebook(id: nb.id, to: "New")
        let pkgURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pkgURL.path)) // dir name unchanged
        XCTAssertEqual(try SketchbookPackage.open(at: pkgURL).manifest.title, "New")
        let listed = try await store.notebooks(in: "")
        XCTAssertEqual(listed.first?.title, "New")
    }

    func testRenameFolderRewritesDescendantPaths() async throws {
        _ = try await store.createFolder(named: "Uni", in: "")
        _ = try await store.createFolder(named: "Calc", in: "Uni")
        let nb = try await store.createNotebook(titled: "N", in: "Uni/Calc",
                                                paper: Self.defaultPaper, cover: "red")
        let newPath = try await store.renameFolder(path: "Uni", to: "University")
        XCTAssertEqual(newPath, "University")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("Library/University/Calc").path))
        let moved = try await store.notebooks(in: "University/Calc")
        XCTAssertEqual(moved.map(\.id), [nb.id])
        let subfolders = try await store.folders(in: "University")
        XCTAssertEqual(subfolders.map(\.path), ["University/Calc"])
    }

    func testMoveNotebook() async throws {
        _ = try await store.createFolder(named: "A", in: "")
        _ = try await store.createFolder(named: "B", in: "")
        let nb = try await store.createNotebook(titled: "N", in: "A",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.moveNotebook(id: nb.id, toFolder: "B")
        let inA = try await store.notebooks(in: "A")
        let inB = try await store.notebooks(in: "B")
        XCTAssertEqual(inA, [])
        XCTAssertEqual(inB.map(\.id), [nb.id])
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("Library/B/\(nb.id.uuidString).sketchbook").path))
    }

    func testMoveFolderRejectsOwnSubtree() async throws {
        _ = try await store.createFolder(named: "A", in: "")
        _ = try await store.createFolder(named: "Sub", in: "A")
        await XCTAssertThrowsErrorAsync(try await self.store.moveFolder(path: "A", toFolder: "A/Sub"))
    }

    func testDuplicateNotebookGetsNewIdentity() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        let copy = try await store.duplicateNotebook(id: nb.id)
        XCTAssertNotEqual(copy.id, nb.id)
        XCTAssertEqual(copy.title, "N copy")
        let all = try await store.notebooks(in: "")
        XCTAssertEqual(all.count, 2)
        let copyURL = root.appendingPathComponent("Library/\(copy.id.uuidString).sketchbook")
        XCTAssertEqual(try SketchbookPackage.open(at: copyURL).manifest.id, copy.id)
        // Index modifiedAt must match the on-disk manifest exactly
        let diskManifest = try SketchbookPackage.open(at: copyURL).manifest
        XCTAssertEqual(copy.modifiedAt, diskManifest.modifiedAt)
    }

    func testDuplicateResetsLastOpenedAt() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        // Simulate the source having been opened (markOpened arrives in a later task)
        let srcURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        var src = try SketchbookPackage.open(at: srcURL)
        src.manifest.lastOpenedAt = Date()
        try src.writeManifest(touch: false)

        let copy = try await store.duplicateNotebook(id: nb.id)
        XCTAssertNil(copy.lastOpenedAt)
        let copyURL = root.appendingPathComponent("Library/\(copy.id.uuidString).sketchbook")
        let diskManifest = try SketchbookPackage.open(at: copyURL).manifest
        XCTAssertNil(diskManifest.lastOpenedAt)
    }

    func testRenameFolderRejectsInvalidNames() async throws {
        _ = try await store.createFolder(named: "Ok", in: "")
        for bad in ["   ", ".", ".."] {
            do {
                _ = try await store.renameFolder(path: "Ok", to: bad)
                XCTFail("expected invalidName for \(bad)")
            } catch let error as LibraryError {
                guard case .invalidName = error else { return XCTFail("wrong error \(error)") }
            }
        }
    }

    func testRenameFolderCollisionGetsSuffix() async throws {
        _ = try await store.createFolder(named: "A", in: "")
        _ = try await store.createFolder(named: "B", in: "")
        let newPath = try await store.renameFolder(path: "A", to: "B")
        XCTAssertEqual(newPath, "B 2")
    }

    func testMoveFolderRejectsExactSelf() async throws {
        _ = try await store.createFolder(named: "A", in: "")
        await XCTAssertThrowsErrorAsync(try await self.store.moveFolder(path: "A", toFolder: "A"))
    }

    func testFavoriteNotebookPersistsToManifest() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.setNotebookFavorite(id: nb.id, true)
        let favs = try await store.favorites()
        XCTAssertEqual(favs.notebooks.map(\.id), [nb.id])
        let pkgURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        XCTAssertTrue(try SketchbookPackage.open(at: pkgURL).manifest.favorite)
    }

    func testFavoriteFolderPersistsToSidecar() async throws {
        let folder = try await store.createFolder(named: "Uni", in: "")
        try await store.setFolderFavorite(path: folder.path, true)
        let favs = try await store.favorites()
        XCTAssertEqual(favs.folders.map(\.path), ["Uni"])
        let data = try Data(contentsOf: root.appendingPathComponent("Library/Uni/.folder.json"))
        XCTAssertTrue(try LibraryJSON.decode(FolderMetadata.self, from: data).favorite)
    }

    func testSetTagsDeduplicates() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.setTags(id: nb.id, tags: ["a", "a", " a ", "b"])
        let listed = try await store.notebooks(in: "")
        XCTAssertEqual(listed.first?.tags, ["a", "b"])
        let pkgURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        XCTAssertEqual(try SketchbookPackage.open(at: pkgURL).manifest.tags, ["a", "b"])
    }

    func testRenameTagMergesIntoExisting() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.setTags(id: nb.id, tags: ["exam", "lecture"])
        try await store.renameTag("exam", to: "lecture")
        let tagged = try await store.notebooks(tagged: "lecture")
        XCTAssertEqual(tagged.count, 1)
        XCTAssertEqual(tagged.first?.tags, ["lecture"])
        let tags = try await store.allTags()
        XCTAssertEqual(tags, ["lecture"])
    }

    func testTagsRoundTripAndRename() async throws {
        let a = try await store.createNotebook(titled: "A", in: "",
                                               paper: Self.defaultPaper, cover: "red")
        let b = try await store.createNotebook(titled: "B", in: "",
                                               paper: Self.defaultPaper, cover: "red")
        try await store.setTags(id: a.id, tags: ["exam", "lecture"])
        try await store.setTags(id: b.id, tags: ["exam"])
        var tags = try await store.allTags()
        XCTAssertEqual(tags, ["exam", "lecture"])
        let tagged = try await store.notebooks(tagged: "exam")
        XCTAssertEqual(tagged.count, 2)

        try await store.renameTag("exam", to: "final")
        tags = try await store.allTags()
        XCTAssertEqual(tags, ["final", "lecture"])
        let aURL = root.appendingPathComponent("Library/\(a.id.uuidString).sketchbook")
        XCTAssertEqual(try SketchbookPackage.open(at: aURL).manifest.tags.sorted(),
                       ["final", "lecture"])

        try await store.deleteTag("final")
        tags = try await store.allTags()
        XCTAssertEqual(tags, ["lecture"])
    }

    func testTrashAndRestoreNotebook() async throws {
        _ = try await store.createFolder(named: "Uni", in: "")
        let nb = try await store.createNotebook(titled: "N", in: "Uni",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.trashNotebook(id: nb.id)
        let afterTrash = try await store.notebooks(in: "Uni")
        XCTAssertEqual(afterTrash, [])
        let items = try await store.trashItems()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].displayName, "N")

        try await store.restore(trashID: items[0].id)
        let restored = try await store.notebooks(in: "Uni")
        XCTAssertEqual(restored.map(\.id), [nb.id])
        let emptyTrash = try await store.trashItems()
        XCTAssertEqual(emptyTrash, [])
    }

    func testRestoreRecreatesMissingParentFolders() async throws {
        _ = try await store.createFolder(named: "Uni", in: "")
        let nb = try await store.createNotebook(titled: "N", in: "Uni",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.trashNotebook(id: nb.id)
        try await store.trashFolder(path: "Uni")
        let items = try await store.trashItems()
        let nbItem = items.first { $0.kind == .notebook }!
        try await store.restore(trashID: nbItem.id)
        let restored = try await store.notebooks(in: "Uni")
        XCTAssertEqual(restored.map(\.id), [nb.id])
        let rootFolders = try await store.folders(in: "")
        XCTAssertEqual(rootFolders.map(\.name), ["Uni"])
    }

    func testEmptyExpiredDeletesOnlyOldItems() async throws {
        let nb = try await store.createNotebook(titled: "Old", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        let nb2 = try await store.createNotebook(titled: "Fresh", in: "",
                                                 paper: Self.defaultPaper, cover: "red")
        let past = Date(timeIntervalSinceNow: -40 * 24 * 3600)
        try await store.trashNotebook(id: nb.id, now: past)
        try await store.trashNotebook(id: nb2.id)
        try await store.emptyExpired(now: Date())
        let remaining = try await store.trashItems()
        XCTAssertEqual(remaining.map(\.displayName), ["Fresh"])
    }

    func testDeletePermanentlyRemovesEverything() async throws {
        let nb = try await store.createNotebook(titled: "Gone", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.trashNotebook(id: nb.id)
        let items = try await store.trashItems()
        try await store.deletePermanently(trashID: items[0].id)
        let after = try await store.trashItems()
        XCTAssertEqual(after, [])
        let trashDir = root.appendingPathComponent("Trash")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: trashDir.path)
        XCTAssertEqual(leftovers, [])
    }

    func testRestoreFolderWithNameCollisionGetsSuffix() async throws {
        _ = try await store.createFolder(named: "Uni", in: "")
        try await store.trashFolder(path: "Uni")
        _ = try await store.createFolder(named: "Uni", in: "")   // recreate same name
        let items = try await store.trashItems()
        try await store.restore(trashID: items[0].id)
        let rootFolders = try await store.folders(in: "")
        XCTAssertEqual(rootFolders.map(\.name), ["Uni", "Uni 2"])
    }

    func testTrashItemsNewestFirst() async throws {
        let a = try await store.createNotebook(titled: "A", in: "",
                                               paper: Self.defaultPaper, cover: "red")
        let b = try await store.createNotebook(titled: "B", in: "",
                                               paper: Self.defaultPaper, cover: "red")
        try await store.trashNotebook(id: a.id, now: Date(timeIntervalSinceNow: -100))
        try await store.trashNotebook(id: b.id, now: Date())
        let items = try await store.trashItems()
        XCTAssertEqual(items.map(\.displayName), ["B", "A"])
    }

    func testFavoriteSurvivesFolderTrashRestore() async throws {
        _ = try await store.createFolder(named: "Uni", in: "")
        let nb = try await store.createNotebook(titled: "N", in: "Uni",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.setNotebookFavorite(id: nb.id, true)
        try await store.trashFolder(path: "Uni")
        let items = try await store.trashItems()
        try await store.restore(trashID: items[0].id)
        let favs = try await store.favorites()
        XCTAssertEqual(favs.notebooks.map(\.id), [nb.id])
    }

    func testMarkOpenedDrivesRecentsAndSurvivesRebuild() async throws {
        let a = try await store.createNotebook(titled: "A", in: "",
                                               paper: Self.defaultPaper, cover: "red")
        let b = try await store.createNotebook(titled: "B", in: "",
                                               paper: Self.defaultPaper, cover: "red")
        try await store.markOpened(id: a.id, now: Date(timeIntervalSinceNow: -60))
        try await store.markOpened(id: b.id, now: Date())
        let recents = try await store.recents(limit: 10)
        XCTAssertEqual(recents.map(\.title), ["B", "A"])

        // lastOpenedAt lives in the manifest, so it survives a rebuild (spec §3)
        try await store.rebuildIndex()
        let afterRebuild = try await store.recents(limit: 10)
        XCTAssertEqual(afterRebuild.map(\.title), ["B", "A"])
    }

    func testSearchMatchesTitlesAndTags() async throws {
        _ = try await store.createFolder(named: "University", in: "")
        let nb = try await store.createNotebook(titled: "Calculus Notes", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.setTags(id: nb.id, tags: ["exam"])
        _ = try await store.createNotebook(titled: "Shopping", in: "",
                                           paper: Self.defaultPaper, cover: "red")

        let byTitle = try await store.search("calc")
        XCTAssertEqual(byTitle.notebooks.map(\.title), ["Calculus Notes"])
        let byTag = try await store.search("exam")
        XCTAssertEqual(byTag.notebooks.map(\.title), ["Calculus Notes"])
        let folderHit = try await store.search("univ")
        XCTAssertEqual(folderHit.folders.map(\.name), ["University"])
        let miss = try await store.search("zzz")
        XCTAssertEqual(miss.notebooks, [])
    }

    func testOpenNotebookReturnsManifest() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        let opened = try await store.openNotebook(id: nb.id)
        XCTAssertEqual(opened.manifest.id, nb.id)
    }

    func testRecentsWithNonPositiveLimit() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        try await store.markOpened(id: nb.id)
        let zero = try await store.recents(limit: 0)
        XCTAssertEqual(zero, [])
        let negative = try await store.recents(limit: -1)
        XCTAssertEqual(negative, [])
    }

    func testRebuildNormalizesManifestTags() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        // Write messy tags straight into the manifest, bypassing setTags.
        let pkgURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        var pkg = try SketchbookPackage.open(at: pkgURL)
        pkg.manifest.tags = [" exam", "exam", "", "lecture "]
        try pkg.writeManifest(touch: false)

        try await store.rebuildIndex()
        let tagged = try await store.notebooks(tagged: "exam")
        XCTAssertEqual(tagged.map(\.id), [nb.id])
        let listed = try await store.notebooks(in: "")
        XCTAssertEqual(listed.first?.tags, ["exam", "lecture"])
    }

    func testImportListAndUseCustomTemplate() async throws {
        let source = root.appendingPathComponent("paper.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: source) // content doesn't matter to the store
        let template = try await store.importTemplate(from: source, named: "Cornell")
        let imported = try await store.templates()
        XCTAssertEqual(imported.map(\.name), ["Cornell"])

        // Using it copies the file INTO the package (self-contained packages, spec §2)
        let nb = try await store.createNotebook(
            titled: "N", in: "",
            paper: PaperSpec(template: .custom, customRef: nil, size: .a4, orientation: .portrait),
            cover: "red", customTemplate: template.id)
        let pkgURL = root.appendingPathComponent("Library/\(nb.id.uuidString).sketchbook")
        let manifest = try SketchbookPackage.open(at: pkgURL).manifest
        XCTAssertNotNil(manifest.paper.customRef)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: pkgURL.appendingPathComponent(manifest.paper.customRef!).path))

        try await store.deleteTemplate(id: template.id)
        let remaining = try await store.templates()
        XCTAssertEqual(remaining, [])
        // Already-created notebook keeps its embedded copy
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: pkgURL.appendingPathComponent(manifest.paper.customRef!).path))
    }
}

@MainActor
func XCTAssertThrowsErrorAsync(_ expression: @autoclosure () async throws -> some Any,
                               file: StaticString = #filePath, line: UInt = #line) async {
    do {
        _ = try await expression()
        XCTFail("expected error", file: file, line: line)
    } catch {}
}
