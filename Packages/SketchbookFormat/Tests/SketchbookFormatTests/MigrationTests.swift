import XCTest
@testable import SketchbookFormat

final class MigrationTests: XCTestCase {
    func testRefusesNewerFormat() throws {
        var manifest = NotebookManifest.new(title: "T",
            paper: PaperSpec(template: .blank, size: .a4, orientation: .portrait), cover: "red")
        manifest.formatVersion = NotebookManifest.currentFormatVersion + 1
        let data = try manifest.encoded()
        XCTAssertThrowsError(try FormatMigration.loadManifest(from: data)) { error in
            guard case let FormatError.newerFormat(v) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertEqual(v, NotebookManifest.currentFormatVersion + 1)
        }
    }

    func testLoadsCurrentFormat() throws {
        let manifest = NotebookManifest.new(title: "T",
            paper: PaperSpec(template: .blank, size: .a4, orientation: .portrait), cover: "red")
        let loaded = try FormatMigration.loadManifest(from: try manifest.encoded())
        XCTAssertEqual(loaded.id, manifest.id)
    }

    func testCorruptDataThrowsCorruptManifest() {
        XCTAssertThrowsError(try FormatMigration.loadManifest(from: Data("not json".utf8))) { error in
            guard case FormatError.corruptManifest = error else {
                return XCTFail("wrong error: \(error)")
            }
        }
    }
}
