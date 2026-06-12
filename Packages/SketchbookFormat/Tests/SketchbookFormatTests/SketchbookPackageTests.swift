import XCTest
@testable import SketchbookFormat

final class SketchbookPackageTests: XCTestCase {
    var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testCreateThenOpen() throws {
        let paper = PaperSpec(template: .grid, size: .letter, orientation: .landscape)
        let pkg = try SketchbookPackage.create(in: tempDir, title: "Physics", paper: paper, cover: "blue")

        XCTAssertEqual(pkg.url.pathExtension, SketchbookPackage.fileExtension)
        XCTAssertEqual(pkg.url.deletingPathExtension().lastPathComponent, pkg.manifest.id.uuidString)
        // First page drawing file exists (empty in Phase 1)
        let pageFile = pkg.url.appendingPathComponent("pages/\(pkg.manifest.pages[0].id.uuidString).drawing")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pageFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pkg.url.appendingPathComponent("assets").path))

        let reopened = try SketchbookPackage.open(at: pkg.url)
        XCTAssertEqual(reopened.manifest.title, "Physics")
        XCTAssertEqual(reopened.manifest.paper, paper)
    }

    func testWriteManifestPersists() throws {
        let paper = PaperSpec(template: .ruled, size: .a4, orientation: .portrait)
        var pkg = try SketchbookPackage.create(in: tempDir, title: "Old", paper: paper, cover: "red")
        pkg.manifest.title = "New"
        try pkg.writeManifest()
        XCTAssertEqual(try SketchbookPackage.open(at: pkg.url).manifest.title, "New")
    }

    func testOpenCorruptManifestThrows() throws {
        let pkg = try SketchbookPackage.create(in: tempDir, title: "X",
            paper: PaperSpec(template: .blank, size: .a4, orientation: .portrait), cover: "gray")
        try "not json".write(to: pkg.manifestURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try SketchbookPackage.open(at: pkg.url)) { error in
            guard case FormatError.corruptManifest = error else {
                return XCTFail("wrong error: \(error)")
            }
        }
    }

    func testOpenMissingManifestThrows() throws {
        let bogus = tempDir.appendingPathComponent("X.sketchbook", isDirectory: true)
        try FileManager.default.createDirectory(at: bogus, withIntermediateDirectories: true)
        XCTAssertThrowsError(try SketchbookPackage.open(at: bogus)) { error in
            guard case FormatError.corruptManifest = error else {
                return XCTFail("wrong error: \(error)")
            }
        }
    }
}
