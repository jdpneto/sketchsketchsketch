import XCTest
@testable import SketchbookFormat

final class ManifestTests: XCTestCase {
    func testManifestRoundTrip() throws {
        let now = ISO8601DateFormatter().date(from: "2026-06-12T10:00:00Z")!
        var manifest = NotebookManifest.new(title: "Calc Notes",
                                            paper: PaperSpec(template: .ruled, size: .a4, orientation: .portrait),
                                            cover: "red",
                                            now: now)
        manifest.tags = ["exam", "lecture"]
        let data = try manifest.encoded()
        let decoded = try NotebookManifest.decode(from: data)
        XCTAssertEqual(decoded, manifest)
        XCTAssertEqual(decoded.formatVersion, NotebookManifest.currentFormatVersion)
        XCTAssertEqual(decoded.pages.count, 1)
    }

    func testPageSizesInPoints() {
        XCTAssertEqual(PageSize.a4.pointSize, CGSize(width: 595, height: 842))
        XCTAssertEqual(PageSize.letter.pointSize, CGSize(width: 612, height: 792))
    }
}
