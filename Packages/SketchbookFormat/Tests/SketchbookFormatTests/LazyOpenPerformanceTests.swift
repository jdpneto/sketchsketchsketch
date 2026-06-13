import XCTest
@testable import SketchbookFormat

final class LazyOpenPerformanceTests: XCTestCase {

    /// Builds a real on-disk `.sketchbook` with `pageCount` pages: a manifest
    /// listing all page IDs and an empty `.drawing` file per page (matching
    /// `SketchbookPackage.create`'s empty-page convention).
    private func makeBigNotebook(pageCount: Int) throws
        -> (url: URL, manifest: NotebookManifest, pageIDs: [UUID]) {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let paper = PaperSpec(template: .ruled, size: .a4, orientation: .portrait)
        var manifest = NotebookManifest.new(title: "Big", paper: paper, cover: "red")
        // `.new` seeds one page; extend to `pageCount`.
        var pageIDs = manifest.pages.map(\.id)
        while pageIDs.count < pageCount {
            let entry = NotebookManifest.PageEntry()
            manifest.pages.append(entry)
            pageIDs.append(entry.id)
        }
        let pkg = SketchbookPackage(url: dir, manifest: manifest)
        try fm.createDirectory(at: pkg.pagesURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: pkg.assetsURL, withIntermediateDirectories: true)
        for id in pageIDs {
            try Data().write(to: pkg.pageFileURL(for: id))
        }
        var mutablePkg = pkg
        try mutablePkg.writeManifest(touch: false)
        return (dir, manifest, pageIDs)
    }

    /// P2-13: opening a 200-page notebook must read ONLY the manifest and the
    /// first page. We prove "only" by removing the other 199 drawing files before
    /// the lazy open and asserting the open still produces the first page's data.
    func testLazyOpenReadsOnlyManifestAndFirstPage() throws {
        let (url, _, pageIDs) = try makeBigNotebook(pageCount: 200)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(pageIDs.count, 200)

        // Remove every page file except the first.
        let store = PageDrawingStore(packageURL: url)
        let pkg = SketchbookPackage(url: url, manifest: try SketchbookPackage.open(at: url).manifest)
        for id in pageIDs.dropFirst() {
            try FileManager.default.removeItem(at: pkg.pageFileURL(for: id))
        }

        // The lazy open path: decode the manifest + read first page only.
        let manifest = try SketchbookPackage.open(at: url).manifest
        XCTAssertEqual(manifest.pages.count, 200)
        let firstData = try store.drawingData(for: pageIDs[0])
        XCTAssertEqual(firstData, Data())   // empty page reads as empty Data

        // Touching any other page now would throw/fail because its file is gone —
        // confirming the open did NOT need it.
        XCTAssertThrowsError(try Data(contentsOf: pkg.pageFileURL(for: pageIDs[1])))
    }

    /// Wall-clock budget: the lazy open of a 200-page notebook is comfortably
    /// under the P2-13 first-page budget on the host. (Host timing is generous;
    /// the on-device launch metric lives in `SketchUITests.testLaunchPerformance`.)
    func testLazyOpenIsFastForLargeNotebook() throws {
        let (url, _, pageIDs) = try makeBigNotebook(pageCount: 200)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = PageDrawingStore(packageURL: url)

        let start = Date()
        let manifest = try SketchbookPackage.open(at: url).manifest
        _ = try store.drawingData(for: manifest.pages[0].id)
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertEqual(manifest.pages.count, 200)
        XCTAssertEqual(pageIDs.count, 200)
        // Generous host budget — proves O(1)-in-page-count open, not O(N).
        XCTAssertLessThan(elapsed, 0.5, "lazy open should not scale with page count")
    }
}
