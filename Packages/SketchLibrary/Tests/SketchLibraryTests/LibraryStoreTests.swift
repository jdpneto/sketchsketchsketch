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
}
