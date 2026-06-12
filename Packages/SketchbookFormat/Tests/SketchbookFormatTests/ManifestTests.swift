import XCTest
@testable import SketchbookFormat

// Helper: round a Date to millisecond precision so encode→decode round-trips
// survive ISO8601 encoding (which only writes 3 fractional decimal places).
private extension Date {
    func roundedToMilliseconds() -> Date {
        Date(timeIntervalSince1970: (timeIntervalSince1970 * 1000).rounded() / 1000)
    }
}

final class ManifestTests: XCTestCase {

    // MARK: - Issue 1: round-trip with real fractional Date()

    func testManifestRoundTripWithFractionalDate() throws {
        // Use a date with fractional milliseconds — encode→decode must be equal.
        // ISO8601 with .withFractionalSeconds encodes to millisecond precision (3 dp),
        // so we pre-round to milliseconds so the Equatable check is exact.
        let now = Date().roundedToMilliseconds()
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

    // MARK: - Issue 2: wire-format fixture test (locks on-disk format against silent key renames)

    func testDecodeFromWireFormatFixture() throws {
        let fixedUUID = "12345678-1234-1234-1234-123456789ABC"
        let json = """
        {
            "cover": "red",
            "createdAt": "2026-06-12T10:00:00.500Z",
            "favorite": false,
            "formatVersion": 1,
            "id": "\(fixedUUID)",
            "lastOpenedAt": null,
            "modifiedAt": "2026-06-12T10:00:00Z",
            "pages": [
                {
                    "id": "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA",
                    "paperOverride": null
                }
            ],
            "paper": {
                "customRef": null,
                "orientation": "portrait",
                "size": "a4",
                "template": "ruled"
            },
            "tags": ["sketch"],
            "title": "Wire Format Test"
        }
        """
        let data = Data(json.utf8)
        let manifest = try NotebookManifest.decode(from: data)

        XCTAssertEqual(manifest.title, "Wire Format Test")
        XCTAssertEqual(manifest.cover, "red")
        XCTAssertEqual(manifest.tags, ["sketch"])
        XCTAssertEqual(manifest.formatVersion, 1)
        XCTAssertEqual(manifest.paper.template, .ruled)
        XCTAssertEqual(manifest.pages.count, 1)
        // createdAt has fractional seconds: 2026-06-12T10:00:00.500Z
        // = 1781258400.5 seconds since epoch
        XCTAssertEqual(manifest.createdAt.timeIntervalSince1970, 1781258400.5, accuracy: 0.001)
        // modifiedAt has no fractional seconds: should also parse
        XCTAssertEqual(manifest.modifiedAt.timeIntervalSince1970, 1781258400.0, accuracy: 0.001)
    }

    // MARK: - Issue 3: round-trip non-nil lastOpenedAt

    func testRoundTripNonNilLastOpenedAt() throws {
        // All dates must be pre-rounded to milliseconds so encode→decode equality holds.
        let now = Date().roundedToMilliseconds()
        var manifest = NotebookManifest.new(
            title: "Last Opened Test",
            paper: PaperSpec(template: .blank, size: .letter, orientation: .landscape),
            cover: "blue",
            now: now
        )
        manifest.lastOpenedAt = now
        let data = try manifest.encoded()
        let decoded = try NotebookManifest.decode(from: data)
        XCTAssertEqual(decoded, manifest)
        XCTAssertNotNil(decoded.lastOpenedAt)
    }

    // MARK: - Existing tests

    func testPageSizesInPoints() {
        XCTAssertEqual(PageSize.a4.pointSize, CGSize(width: 595, height: 842))
        XCTAssertEqual(PageSize.letter.pointSize, CGSize(width: 612, height: 792))
    }
}
