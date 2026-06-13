import XCTest
@testable import SketchbookFormat

final class PageDrawingStoreTests: XCTestCase {
    var tempDir: URL!
    var packageURL: URL!
    var store: PageDrawingStore!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        // A real package on disk, created the canonical way, so paths line up.
        let paper = PaperSpec(template: .blank, size: .a4, orientation: .portrait)
        let pkg = try SketchbookPackage.create(in: tempDir, title: "Notes", paper: paper, cover: "gray")
        packageURL = pkg.url
        store = PageDrawingStore(packageURL: packageURL)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testWriteThenReadRoundTrip() throws {
        let id = UUID()
        let payload = Data([0x01, 0x02, 0x03, 0xFF])
        try store.writeDrawingData(payload, for: id)
        let read = try store.drawingData(for: id)
        XCTAssertEqual(read, payload)
    }

    func testWriteUsesSketchbookPackagePathConvention() throws {
        let id = UUID()
        try store.writeDrawingData(Data([0xAB]), for: id)
        // The file must live exactly where SketchbookPackage expects it.
        let expected = packageURL
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).drawing")
        XCTAssertTrue(FileManager.default.fileExists(atPath: expected.path))
    }

    func testReadMissingFileReturnsEmptyData() throws {
        let read = try store.drawingData(for: UUID())
        XCTAssertEqual(read, Data())
    }

    func testReadEmptyFileReturnsEmptyData() throws {
        let id = UUID()
        try store.createEmptyPageFile(for: id)
        let read = try store.drawingData(for: id)
        XCTAssertEqual(read, Data())
    }

    func testCreateEmptyPageFileCreatesEmptyFileOnDisk() throws {
        let id = UUID()
        try store.createEmptyPageFile(for: id)
        let url = packageURL
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).drawing")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: url), Data())
    }

    func testCreateEmptyPageFileMakesPagesDirectoryWhenAbsent() throws {
        // A bare package directory with no pages/ subdirectory.
        let bareURL = tempDir.appendingPathComponent("\(UUID().uuidString).sketchbook", isDirectory: true)
        try FileManager.default.createDirectory(at: bareURL, withIntermediateDirectories: true)
        let bareStore = PageDrawingStore(packageURL: bareURL)
        let id = UUID()
        try bareStore.createEmptyPageFile(for: id)
        let url = bareURL
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).drawing")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testWriteCreatesPagesDirectoryWhenAbsent() throws {
        let bareURL = tempDir.appendingPathComponent("\(UUID().uuidString).sketchbook", isDirectory: true)
        try FileManager.default.createDirectory(at: bareURL, withIntermediateDirectories: true)
        let bareStore = PageDrawingStore(packageURL: bareURL)
        let id = UUID()
        try bareStore.writeDrawingData(Data([0x09]), for: id)
        let read = try bareStore.drawingData(for: id)
        XCTAssertEqual(read, Data([0x09]))
    }

    func testWriteOverwritesExisting() throws {
        let id = UUID()
        try store.writeDrawingData(Data([0x01]), for: id)
        try store.writeDrawingData(Data([0x02, 0x03]), for: id)
        XCTAssertEqual(try store.drawingData(for: id), Data([0x02, 0x03]))
    }

    func testDeletePageFileRemovesIt() throws {
        let id = UUID()
        try store.writeDrawingData(Data([0x42]), for: id)
        try store.deletePageFile(for: id)
        let url = packageURL
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).drawing")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testDeleteMissingFileIsNoOp() throws {
        // Must not throw when the file is already absent.
        XCTAssertNoThrow(try store.deletePageFile(for: UUID()))
    }
}
