import XCTest
import SketchbookFormat   // NOT @testable — proves public API surface
@testable import SketchLibrary

final class SketchLibraryTests: XCTestCase {
    func testCanConstructFormatTypesAcrossModules() {
        let paper = PaperSpec(template: .ruled, size: .a4, orientation: .portrait)
        var manifest = NotebookManifest.new(title: "X", paper: paper, cover: "red")
        manifest.formatVersion = NotebookManifest.currentFormatVersion
        XCTAssertEqual(manifest.paper.renderSize, CGSize(width: 595, height: 842))
    }
}
