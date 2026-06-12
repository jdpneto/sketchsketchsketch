# Phase 1 — Foundation & Library Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the app shell, the versioned `.sketchbook` document format, and the sidebar+grid library (folders, favorites, recents, tags, trash, simple search) per `docs/specs/2026-06-12-phase-1-foundation-library-design.md` (P1-01..P1-14).

**Architecture:** Two pure-Foundation local SPM packages — `SketchbookFormat` (manifest, package I/O, versioning, paper geometry) and `SketchLibrary` (SwiftData index + `LibraryStore` actor over a directory-tree-as-truth store) — consumed by a SwiftUI iPad app target. All mutations: filesystem first, index second. UI reads Sendable DTOs from the store via a `@MainActor` view model (no `@Query`, avoids Swift 6 SwiftData concurrency pitfalls).

**Tech Stack:** Swift 6, SwiftUI, SwiftData, CoreGraphics, XcodeGen (project generation), XCTest. Packages target iOS 18 + macOS 15 so `swift test` runs fast on the host Mac.

**Spec notes:**
1. The spec places the `UIDocument` subclass in `SketchbookFormat`; it moves to the app target instead because UIKit isn't available in macOS-testable packages. Phase 1 needs no `UIDocument` yet (no in-document editing); it arrives with the Phase 2 canvas. Format logic stays in the package either way.
2. Spec §6 says folder name collisions "prompt with a suffixed suggestion"; this plan auto-applies the suffix silently ("Work" → "Work 2") — same outcome, no extra dialog. Revisit only if users find it surprising.

**Conventions used throughout:**
- Folder paths are `String`s relative to `Library/` — `""` is the root, `"University/Calculus"` is nested. Never absolute.
- Run package tests from the package directory: `swift test`. Build the app with `xcodebuild` against an iPad simulator.
- Commit after every green test run. Never commit red.
- `XCTAssertEqual`/`XCTAssertTrue` take **non-async autoclosures** — `await` is illegal inside them. Always bind first: `let x = try await store.foo()` then `XCTAssertEqual(x, …)`. The test code below already follows this; keep the pattern for any test you add.

---

### Task 1: Project scaffold (P1-01)

**Files:**
- Create: `project.yml`, `App/SketchApp.swift`, `App/LibraryPlaceholderView.swift`
- Modify: `.gitignore` (already ignores Xcode noise)

- [ ] **Step 1: Install XcodeGen if missing**

Run: `which xcodegen || brew install xcodegen`
Expected: path to xcodegen.

- [ ] **Step 2: Write `project.yml`**

```yaml
name: SketchSketchSketch
options:
  bundleIdPrefix: com.davidneto
  deploymentTarget:
    iOS: "18.0"
packages:
  SketchbookFormat:
    path: Packages/SketchbookFormat
  SketchLibrary:
    path: Packages/SketchLibrary
targets:
  SketchSketchSketch:
    type: application
    platform: iOS
    sources: [App]
    dependencies:
      - package: SketchbookFormat
      - package: SketchLibrary
    settings:
      base:
        SWIFT_VERSION: "6.0"
        TARGETED_DEVICE_FAMILY: "2"
        GENERATE_INFOPLIST_FILE: YES
        INFOPLIST_KEY_UILaunchScreen_Generation: YES
        INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad: "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"
        PRODUCT_BUNDLE_IDENTIFIER: com.davidneto.sketchsketchsketch
  SketchUITests:
    type: bundle.ui-testing
    platform: iOS
    sources: [UITests]
    dependencies:
      - target: SketchSketchSketch
schemes:
  SketchSketchSketch:
    build:
      targets:
        SketchSketchSketch: all
    test:
      targets: [SketchUITests]
```

(The two packages don't exist until Tasks 2 and 6 — create them as empty stub packages now so generation succeeds: each needs only the `Package.swift` shown at the start of Tasks 2 and 6 plus an empty `Sources/<Name>/<Name>.swift` containing `// placeholder`. Also create `UITests/SketchUITests.swift` with the stub in Step 3.)

- [ ] **Step 3: Write app entry point and stubs**

`App/SketchApp.swift`:
```swift
import SwiftUI

@main
struct SketchApp: App {
    var body: some Scene {
        WindowGroup {
            LibraryPlaceholderView()
        }
    }
}
```

`App/LibraryPlaceholderView.swift`:
```swift
import SwiftUI

struct LibraryPlaceholderView: View {
    var body: some View {
        Text("Sketch Sketch Sketch")
            .font(.largeTitle)
    }
}
```

`UITests/SketchUITests.swift`:
```swift
import XCTest

final class SketchUITests: XCTestCase {
    func testAppLaunches() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Sketch Sketch Sketch"].waitForExistence(timeout: 5))
    }
}
```

- [ ] **Step 4: Generate and build**

Run:
```bash
xcodegen generate
xcodebuild -project SketchSketchSketch.xcodeproj -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' build
```
Expected: `BUILD SUCCEEDED`. (If that simulator name doesn't exist, list with `xcrun simctl list devices available | grep iPad` and use any iPad. Use the same destination in all later tasks.)

- [ ] **Step 5: Commit**

```bash
git add project.yml App UITests Packages
git commit -m "feat: scaffold iPad app target with XcodeGen (P1-01)"
```

---

### Task 2: `SketchbookFormat` — manifest types

**Files:**
- Create: `Packages/SketchbookFormat/Package.swift`
- Create: `Packages/SketchbookFormat/Sources/SketchbookFormat/Manifest.swift`
- Test: `Packages/SketchbookFormat/Tests/SketchbookFormatTests/ManifestTests.swift`

- [ ] **Step 1: Package manifest**

`Packages/SketchbookFormat/Package.swift`:
```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SketchbookFormat",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "SketchbookFormat", targets: ["SketchbookFormat"])],
    targets: [
        .target(name: "SketchbookFormat"),
        .testTarget(name: "SketchbookFormatTests", dependencies: ["SketchbookFormat"]),
    ]
)
```

- [ ] **Step 2: Write the failing test**

`ManifestTests.swift`:
```swift
import XCTest
@testable import SketchbookFormat

final class ManifestTests: XCTestCase {
    func testManifestRoundTrip() throws {
        var manifest = NotebookManifest.new(title: "Calc Notes",
                                            paper: PaperSpec(template: .ruled, size: .a4, orientation: .portrait),
                                            cover: "red")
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
```

- [ ] **Step 3: Run to verify failure**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: compile FAILURE (`NotebookManifest` not defined).

- [ ] **Step 4: Implement `Manifest.swift`**

```swift
import Foundation
import CoreGraphics

public enum PaperTemplate: String, Codable, Sendable, CaseIterable {
    case blank, ruled, grid, dotted, custom
}

public enum PageSize: String, Codable, Sendable, CaseIterable {
    case a4, letter
    public var pointSize: CGSize {
        switch self {
        case .a4: CGSize(width: 595, height: 842)
        case .letter: CGSize(width: 612, height: 792)
        }
    }
}

public enum PageOrientation: String, Codable, Sendable, CaseIterable {
    case portrait, landscape
}

public struct PaperSpec: Codable, Equatable, Sendable {
    public var template: PaperTemplate
    public var customRef: String?
    public var size: PageSize
    public var orientation: PageOrientation

    public init(template: PaperTemplate, customRef: String? = nil,
                size: PageSize, orientation: PageOrientation) {
        self.template = template
        self.customRef = customRef
        self.size = size
        self.orientation = orientation
    }

    /// Page size in points with orientation applied.
    public var renderSize: CGSize {
        let s = size.pointSize
        return orientation == .portrait ? s : CGSize(width: s.height, height: s.width)
    }
}

public struct NotebookManifest: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public struct PageEntry: Codable, Equatable, Sendable {
        public var id: UUID
        public var paperOverride: PaperSpec?
        public init(id: UUID = UUID(), paperOverride: PaperSpec? = nil) {
            self.id = id
            self.paperOverride = paperOverride
        }
    }

    public var formatVersion: Int
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var lastOpenedAt: Date?
    public var tags: [String]
    public var favorite: Bool
    public var cover: String
    public var paper: PaperSpec
    public var pages: [PageEntry]

    public static func new(title: String, paper: PaperSpec, cover: String,
                           now: Date = Date()) -> NotebookManifest {
        NotebookManifest(formatVersion: currentFormatVersion, id: UUID(), title: title,
                         createdAt: now, modifiedAt: now, lastOpenedAt: nil,
                         tags: [], favorite: false, cover: cover, paper: paper,
                         pages: [PageEntry()])
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(from data: Data) throws -> NotebookManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(NotebookManifest.self, from: data)
    }
}
```

Note: ISO8601 truncates sub-second precision, so `Equatable` comparison after a round trip works only because `new(now:)` is the same value both sides. If the round-trip equality assert fails on dates, set `now: ISO8601DateFormatter().date(from: "2026-06-12T10:00:00Z")!` in the test instead of relying on `Date()` — the production code is correct either way.

- [ ] **Step 5: Run to verify pass**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: `Test Suite 'All tests' passed`, 2 tests.

- [ ] **Step 6: Commit**

```bash
git add Packages/SketchbookFormat
git commit -m "feat: notebook manifest types with versioned JSON codec"
```

---

### Task 3: Format version gates (X-11)

**Files:**
- Create: `Packages/SketchbookFormat/Sources/SketchbookFormat/FormatMigration.swift`
- Test: `Packages/SketchbookFormat/Tests/SketchbookFormatTests/MigrationTests.swift`

- [ ] **Step 1: Write the failing tests**

`MigrationTests.swift`:
```swift
import XCTest
@testable import SketchbookFormat

final class MigrationTests: XCTestCase {
    func testRefusesNewerFormat() throws {
        var manifest = NotebookManifest.new(title: "T",
            paper: PaperSpec(template: .blank, size: .a4, orientation: .portrait), cover: "red")
        manifest.formatVersion = NotebookManifest.currentFormatVersion + 1
        let data = try manifest.encoded()
        XCTAssertThrowsError(try FormatMigration.loadManifest(from: data)) { error in
            guard case FormatError.newerFormat(let v) = error else {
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
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: compile FAILURE (`FormatMigration` not defined).

- [ ] **Step 3: Implement `FormatMigration.swift`**

```swift
import Foundation

public enum FormatError: Error, Equatable {
    /// Package written by a newer app version; refuse to open (X-11).
    case newerFormat(Int)
    case corruptManifest
}

public enum FormatMigration {
    private struct VersionProbe: Decodable { let formatVersion: Int }

    /// Single entry point for reading any manifest JSON: version-gates,
    /// migrates older versions forward, throws on corrupt data.
    public static func loadManifest(from data: Data) throws -> NotebookManifest {
        let version: Int
        do {
            version = try JSONDecoder().decode(VersionProbe.self, from: data).formatVersion
        } catch {
            throw FormatError.corruptManifest
        }
        guard version <= NotebookManifest.currentFormatVersion else {
            throw FormatError.newerFormat(version)
        }
        // Future migrations transform the JSON here, step by step (v1->v2->...).
        do {
            return try NotebookManifest.decode(from: data)
        } catch {
            throw FormatError.corruptManifest
        }
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: all 5 tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchbookFormat
git commit -m "feat: format version gate - refuse newer, migrate older (X-11)"
```

---

### Task 4: `.sketchbook` package I/O

**Files:**
- Create: `Packages/SketchbookFormat/Sources/SketchbookFormat/SketchbookPackage.swift`
- Test: `Packages/SketchbookFormat/Tests/SketchbookFormatTests/SketchbookPackageTests.swift`

- [ ] **Step 1: Write the failing tests**

`SketchbookPackageTests.swift`:
```swift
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
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: compile FAILURE (`SketchbookPackage` not defined).

- [ ] **Step 3: Implement `SketchbookPackage.swift`**

```swift
import Foundation

/// Reads/writes a `.sketchbook` file package directory:
///   manifest.json, pages/<uuid>.drawing, assets/
public struct SketchbookPackage: Sendable {
    public static let fileExtension = "sketchbook"

    public let url: URL
    public var manifest: NotebookManifest

    public var manifestURL: URL { url.appendingPathComponent("manifest.json") }
    public var pagesURL: URL { url.appendingPathComponent("pages", isDirectory: true) }
    public var assetsURL: URL { url.appendingPathComponent("assets", isDirectory: true) }

    /// Creates `<UUID>.sketchbook` inside `directory` with one empty page.
    public static func create(in directory: URL, title: String, paper: PaperSpec,
                              cover: String, now: Date = Date()) throws -> SketchbookPackage {
        let manifest = NotebookManifest.new(title: title, paper: paper, cover: cover, now: now)
        let url = directory.appendingPathComponent(
            "\(manifest.id.uuidString).\(fileExtension)", isDirectory: true)
        var pkg = SketchbookPackage(url: url, manifest: manifest)
        let fm = FileManager.default
        try fm.createDirectory(at: pkg.pagesURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: pkg.assetsURL, withIntermediateDirectories: true)
        try Data().write(to: pkg.pageFileURL(for: manifest.pages[0].id))
        try pkg.writeManifest(touch: false)
        return pkg
    }

    public static func open(at url: URL) throws -> SketchbookPackage {
        let manifestURL = url.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL) else {
            throw FormatError.corruptManifest
        }
        return SketchbookPackage(url: url, manifest: try FormatMigration.loadManifest(from: data))
    }

    public func pageFileURL(for pageID: UUID) -> URL {
        pagesURL.appendingPathComponent("\(pageID.uuidString).drawing")
    }

    /// Atomic manifest write; bumps modifiedAt unless `touch` is false.
    public mutating func writeManifest(touch: Bool = true, now: Date = Date()) throws {
        if touch { manifest.modifiedAt = now }
        try manifest.encoded().write(to: manifestURL, options: .atomic)
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: all tests pass (9 total).

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchbookFormat
git commit -m "feat: sketchbook file package create/open/write (P1-02)"
```

---

### Task 5: Paper geometry (P1-09)

Pure geometry so templates render identically in the grid thumbnails, the page
placeholder, and (later) export — and are unit-testable without a GPU.

**Files:**
- Create: `Packages/SketchbookFormat/Sources/SketchbookFormat/PaperGeometry.swift`
- Test: `Packages/SketchbookFormat/Tests/SketchbookFormatTests/PaperGeometryTests.swift`

- [ ] **Step 1: Write the failing tests**

`PaperGeometryTests.swift`:
```swift
import XCTest
@testable import SketchbookFormat

final class PaperGeometryTests: XCTestCase {
    let a4 = CGSize(width: 595, height: 842)

    func testRuledLines() {
        let ys = PaperGeometry.ruledLineYs(in: a4)
        XCTAssertGreaterThan(ys.count, 20)
        XCTAssertEqual(ys.first!, PaperGeometry.topMargin)
        // Even spacing
        let deltas = zip(ys.dropFirst(), ys).map(-)
        XCTAssertTrue(deltas.allSatisfy { abs($0 - PaperGeometry.lineSpacing) < 0.001 })
        XCTAssertLessThanOrEqual(ys.last!, a4.height)
    }

    func testGridLines() {
        let (xs, ys) = PaperGeometry.gridLines(in: a4)
        XCTAssertEqual(xs.first!, 0)
        XCTAssertEqual(ys.first!, 0)
        XCTAssertEqual(xs.count, Int(a4.width / PaperGeometry.gridSpacing) + 1)
    }

    func testDotPositionsAlignToGrid() {
        let dots = PaperGeometry.dotPositions(in: a4)
        XCTAssertFalse(dots.isEmpty)
        XCTAssertTrue(dots.allSatisfy {
            $0.x.truncatingRemainder(dividingBy: PaperGeometry.gridSpacing) == 0 &&
            $0.y.truncatingRemainder(dividingBy: PaperGeometry.gridSpacing) == 0
        })
    }

    func testBlankHasNoLines() {
        XCTAssertTrue(PaperGeometry.ruledLineYs(in: .zero).isEmpty)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: compile FAILURE (`PaperGeometry` not defined).

- [ ] **Step 3: Implement `PaperGeometry.swift`**

```swift
import Foundation
import CoreGraphics

/// Pure geometry for paper templates, in page points. Rendering (color,
/// dark mode) is the view layer's job — see PaperCanvasView in the app.
public enum PaperGeometry {
    public static let lineSpacing: CGFloat = 24
    public static let gridSpacing: CGFloat = 20
    public static let topMargin: CGFloat = 48
    public static let dotRadius: CGFloat = 1.5

    public static func ruledLineYs(in size: CGSize) -> [CGFloat] {
        guard size.height > topMargin else { return [] }
        return Array(stride(from: topMargin, through: size.height - lineSpacing / 2, by: lineSpacing))
    }

    public static func gridLines(in size: CGSize) -> (xs: [CGFloat], ys: [CGFloat]) {
        (Array(stride(from: 0, through: size.width, by: gridSpacing)),
         Array(stride(from: 0, through: size.height, by: gridSpacing)))
    }

    public static func dotPositions(in size: CGSize) -> [CGPoint] {
        let (xs, ys) = gridLines(in: size)
        return xs.flatMap { x in ys.map { y in CGPoint(x: x, y: y) } }
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchbookFormat
git commit -m "feat: testable paper template geometry (P1-09)"
```

---

### Task 6: `SketchLibrary` package — index models, store skeleton, create ops

**Files:**
- Create: `Packages/SketchLibrary/Package.swift`
- Create: `Packages/SketchLibrary/Sources/SketchLibrary/IndexModels.swift`
- Create: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryItems.swift`
- Create: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryStore.swift`
- Test: `Packages/SketchLibrary/Tests/SketchLibraryTests/LibraryStoreTests.swift`

- [ ] **Step 1: Package manifest**

`Packages/SketchLibrary/Package.swift`:
```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SketchLibrary",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "SketchLibrary", targets: ["SketchLibrary"])],
    dependencies: [.package(path: "../SketchbookFormat")],
    targets: [
        .target(name: "SketchLibrary", dependencies: ["SketchbookFormat"]),
        .testTarget(name: "SketchLibraryTests", dependencies: ["SketchLibrary"]),
    ]
)
```

- [ ] **Step 2: Write the failing tests**

`LibraryStoreTests.swift` (this file grows over Tasks 6–11; test helpers defined once here):
```swift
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
}
```

- [ ] **Step 3: Run to verify failure**

Run: `cd Packages/SketchLibrary && swift test`
Expected: compile FAILURE (types not defined).

- [ ] **Step 4: Implement models, DTOs, and store**

`IndexModels.swift`:
```swift
import Foundation
import SwiftData

@Model
public final class NotebookRecord {
    @Attribute(.unique) public var id: UUID
    public var title: String
    public var folderPath: String
    public var tags: [String]
    public var favorite: Bool
    public var cover: String
    public var modifiedAt: Date
    public var lastOpenedAt: Date?

    public init(id: UUID, title: String, folderPath: String, tags: [String],
                favorite: Bool, cover: String, modifiedAt: Date, lastOpenedAt: Date?) {
        self.id = id
        self.title = title
        self.folderPath = folderPath
        self.tags = tags
        self.favorite = favorite
        self.cover = cover
        self.modifiedAt = modifiedAt
        self.lastOpenedAt = lastOpenedAt
    }
}

@Model
public final class FolderRecord {
    @Attribute(.unique) public var path: String
    public var name: String
    public var parentPath: String
    public var favorite: Bool

    public init(path: String, favorite: Bool) {
        self.path = path
        self.name = (path as NSString).lastPathComponent
        self.parentPath = (path as NSString).deletingLastPathComponent
        self.favorite = favorite
    }
}
```

`LibraryItems.swift` (Sendable DTOs crossing the actor boundary, plus shared JSON helpers):
```swift
import Foundation
import SketchbookFormat

public struct NotebookInfo: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var folderPath: String
    public var tags: [String]
    public var favorite: Bool
    public var cover: String
    public var modifiedAt: Date
    public var lastOpenedAt: Date?
}

public struct FolderInfo: Identifiable, Equatable, Sendable {
    public var path: String
    public var name: String
    public var favorite: Bool
    public var id: String { path }
}

/// Sidecar metadata for a library folder (`.folder.json`).
public struct FolderMetadata: Codable, Sendable {
    public var favorite: Bool
    public var createdAt: Date
    public init(favorite: Bool = false, createdAt: Date = Date()) {
        self.favorite = favorite
        self.createdAt = createdAt
    }
}

public enum LibraryJSON {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}

public enum LibraryError: Error, Equatable {
    case folderNotFound(String)
    case notebookNotFound(UUID)
    case invalidName(String)
}
```

`LibraryStore.swift`:
```swift
import Foundation
import SwiftData
import SketchbookFormat

/// Single mutation gateway for the library. Filesystem first, index second
/// (the index is a rebuildable cache — see spec §3).
@ModelActor
public actor LibraryStore {
    public let rootURL: URL

    public init(rootURL: URL, modelContainer: ModelContainer) {
        self.rootURL = rootURL
        self.modelContainer = modelContainer
        let context = ModelContext(modelContainer)
        self.modelExecutor = DefaultSerialModelExecutor(modelContext: context)
    }

    public var libraryURL: URL { rootURL.appendingPathComponent("Library", isDirectory: true) }
    public var trashURL: URL { rootURL.appendingPathComponent("Trash", isDirectory: true) }
    public var templatesURL: URL { rootURL.appendingPathComponent("Templates", isDirectory: true) }

    func directoryURL(forFolder path: String) -> URL {
        path.isEmpty ? libraryURL : libraryURL.appendingPathComponent(path, isDirectory: true)
    }

    func packageURL(id: UUID, folderPath: String) -> URL {
        directoryURL(forFolder: folderPath)
            .appendingPathComponent("\(id.uuidString).\(SketchbookPackage.fileExtension)",
                                    isDirectory: true)
    }

    public func bootstrap() throws {
        let fm = FileManager.default
        for url in [libraryURL, trashURL, templatesURL] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        // Drift check / rebuild added in Task 10.
    }

    // MARK: - Naming

    /// "Work" -> "Work 2" -> "Work 3" until unique among sibling directories.
    func availableFolderName(_ requested: String, in parent: String) -> String {
        let trimmed = requested.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let parentURL = directoryURL(forFolder: parent)
        var candidate = trimmed
        var n = 2
        while FileManager.default.fileExists(atPath: parentURL.appendingPathComponent(candidate).path) {
            candidate = "\(trimmed) \(n)"
            n += 1
        }
        return candidate
    }

    // MARK: - Create

    public func createFolder(named requested: String, in parent: String) throws -> FolderInfo {
        let trimmed = requested.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LibraryError.invalidName(requested) }
        if !parent.isEmpty {
            guard FileManager.default.fileExists(atPath: directoryURL(forFolder: parent).path)
            else { throw LibraryError.folderNotFound(parent) }
        }
        let name = availableFolderName(trimmed, in: parent)
        let path = parent.isEmpty ? name : "\(parent)/\(name)"
        let url = directoryURL(forFolder: path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let meta = FolderMetadata()
        try LibraryJSON.encode(meta).write(to: url.appendingPathComponent(".folder.json"),
                                           options: .atomic)
        let record = FolderRecord(path: path, favorite: meta.favorite)
        modelContext.insert(record)
        try modelContext.save()
        return FolderInfo(path: path, name: name, favorite: false)
    }

    public func createNotebook(titled title: String, in folderPath: String,
                               paper: PaperSpec, cover: String) throws -> NotebookInfo {
        guard FileManager.default.fileExists(atPath: directoryURL(forFolder: folderPath).path)
        else { throw LibraryError.folderNotFound(folderPath) }
        let pkg = try SketchbookPackage.create(in: directoryURL(forFolder: folderPath),
                                               title: title, paper: paper, cover: cover)
        let record = NotebookRecord(id: pkg.manifest.id, title: title, folderPath: folderPath,
                                    tags: [], favorite: false, cover: cover,
                                    modifiedAt: pkg.manifest.modifiedAt, lastOpenedAt: nil)
        modelContext.insert(record)
        try modelContext.save()
        return info(from: record)
    }

    // MARK: - Queries

    func info(from r: NotebookRecord) -> NotebookInfo {
        NotebookInfo(id: r.id, title: r.title, folderPath: r.folderPath, tags: r.tags,
                     favorite: r.favorite, cover: r.cover, modifiedAt: r.modifiedAt,
                     lastOpenedAt: r.lastOpenedAt)
    }

    func notebookRecord(id: UUID) throws -> NotebookRecord {
        var fd = FetchDescriptor<NotebookRecord>(predicate: #Predicate { $0.id == id })
        fd.fetchLimit = 1
        guard let record = try modelContext.fetch(fd).first else {
            throw LibraryError.notebookNotFound(id)
        }
        return record
    }

    func folderRecord(path: String) throws -> FolderRecord {
        var fd = FetchDescriptor<FolderRecord>(predicate: #Predicate { $0.path == path })
        fd.fetchLimit = 1
        guard let record = try modelContext.fetch(fd).first else {
            throw LibraryError.folderNotFound(path)
        }
        return record
    }

    public func notebooks(in folderPath: String) throws -> [NotebookInfo] {
        let fd = FetchDescriptor<NotebookRecord>(
            predicate: #Predicate { $0.folderPath == folderPath },
            sortBy: [SortDescriptor(\.title)])
        return try modelContext.fetch(fd).map(info(from:))
    }

    public func folders(in parent: String) throws -> [FolderInfo] {
        let fd = FetchDescriptor<FolderRecord>(
            predicate: #Predicate { $0.parentPath == parent },
            sortBy: [SortDescriptor(\.name)])
        return try modelContext.fetch(fd).map {
            FolderInfo(path: $0.path, name: $0.name, favorite: $0.favorite)
        }
    }
}
```

Note: `FolderRecord(path:)` uses `parentPath` of `""` for root folders because
`(path as NSString).deletingLastPathComponent` of `"University"` is `""`.

- [ ] **Step 5: Run to verify pass**

Run: `cd Packages/SketchLibrary && swift test`
Expected: 3 tests pass.

- [ ] **Step 6: Regenerate project, confirm app still builds**

Run: `xcodegen generate && xcodebuild -project SketchSketchSketch.xcodeproj -scheme SketchSketchSketch -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' build`
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 7: Commit**

```bash
git add Packages/SketchLibrary
git commit -m "feat: library store actor with SwiftData index, folder/notebook create (P1-04, P1-05)"
```

---

### Task 7: Rename, move, duplicate

**Files:**
- Create: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryStore+Organize.swift`
- Test: append to `LibraryStoreTests.swift`

- [ ] **Step 1: Write the failing tests** (append inside `LibraryStoreTests`)

```swift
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
    }
```

And add this helper at file scope (bottom of `LibraryStoreTests.swift`):
```swift
func XCTAssertThrowsErrorAsync(_ expression: @autoclosure () async throws -> some Any,
                               file: StaticString = #filePath, line: UInt = #line) async {
    do {
        _ = try await expression()
        XCTFail("expected error", file: file, line: line)
    } catch {}
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Packages/SketchLibrary && swift test`
Expected: compile FAILURE (methods not defined).

- [ ] **Step 3: Implement `LibraryStore+Organize.swift`**

```swift
import Foundation
import SwiftData
import SketchbookFormat

extension LibraryStore {
    // MARK: - Rename

    public func renameNotebook(id: UUID, to newTitle: String) throws {
        let record = try notebookRecord(id: id)
        var pkg = try SketchbookPackage.open(at: packageURL(id: id, folderPath: record.folderPath))
        pkg.manifest.title = newTitle
        try pkg.writeManifest()
        record.title = newTitle
        record.modifiedAt = pkg.manifest.modifiedAt
        try modelContext.save()
    }

    /// Returns the folder's new path. Rewrites descendant record paths.
    public func renameFolder(path: String, to requested: String) throws -> String {
        let record = try folderRecord(path: path)
        let newName = availableFolderName(requested, in: record.parentPath)
        let newPath = record.parentPath.isEmpty ? newName : "\(record.parentPath)/\(newName)"
        try FileManager.default.moveItem(at: directoryURL(forFolder: path),
                                         to: directoryURL(forFolder: newPath))
        try repathSubtree(from: path, to: newPath)
        return newPath
    }

    // MARK: - Move

    public func moveNotebook(id: UUID, toFolder destination: String) throws {
        guard FileManager.default.fileExists(atPath: directoryURL(forFolder: destination).path)
        else { throw LibraryError.folderNotFound(destination) }
        let record = try notebookRecord(id: id)
        guard record.folderPath != destination else { return }
        try FileManager.default.moveItem(
            at: packageURL(id: id, folderPath: record.folderPath),
            to: packageURL(id: id, folderPath: destination))
        record.folderPath = destination
        try modelContext.save()
    }

    public func moveFolder(path: String, toFolder destination: String) throws {
        guard destination != path, !destination.hasPrefix(path + "/") else {
            throw LibraryError.invalidName(destination) // can't move into own subtree
        }
        guard FileManager.default.fileExists(atPath: directoryURL(forFolder: destination).path)
        else { throw LibraryError.folderNotFound(destination) }
        let record = try folderRecord(path: path)
        let newName = availableFolderName(record.name, in: destination)
        let newPath = destination.isEmpty ? newName : "\(destination)/\(newName)"
        try FileManager.default.moveItem(at: directoryURL(forFolder: path),
                                         to: directoryURL(forFolder: newPath))
        try repathSubtree(from: path, to: newPath)
    }

    /// Index-only path rewrite after a directory move/rename (FS already done).
    func repathSubtree(from oldPath: String, to newPath: String) throws {
        let oldPrefix = oldPath + "/"
        for record in try modelContext.fetch(FetchDescriptor<FolderRecord>()) {
            if record.path == oldPath {
                record.path = newPath
                record.name = (newPath as NSString).lastPathComponent
                record.parentPath = (newPath as NSString).deletingLastPathComponent
            } else if record.path.hasPrefix(oldPrefix) {
                record.path = newPath + "/" + String(record.path.dropFirst(oldPrefix.count))
                record.parentPath = (record.path as NSString).deletingLastPathComponent
            }
        }
        for record in try modelContext.fetch(FetchDescriptor<NotebookRecord>()) {
            if record.folderPath == oldPath {
                record.folderPath = newPath
            } else if record.folderPath.hasPrefix(oldPrefix) {
                record.folderPath = newPath + "/" + String(record.folderPath.dropFirst(oldPrefix.count))
            }
        }
        try modelContext.save()
    }

    // MARK: - Duplicate

    public func duplicateNotebook(id: UUID) throws -> NotebookInfo {
        let record = try notebookRecord(id: id)
        let sourceURL = packageURL(id: id, folderPath: record.folderPath)
        var manifest = try SketchbookPackage.open(at: sourceURL).manifest
        manifest.id = UUID()
        manifest.title = record.title + " copy"
        manifest.createdAt = Date()
        manifest.favorite = false
        let destURL = packageURL(id: manifest.id, folderPath: record.folderPath)
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        var pkg = SketchbookPackage(url: destURL, manifest: manifest)
        try pkg.writeManifest()
        let copy = NotebookRecord(id: manifest.id, title: manifest.title,
                                  folderPath: record.folderPath, tags: manifest.tags,
                                  favorite: false, cover: manifest.cover,
                                  modifiedAt: manifest.modifiedAt, lastOpenedAt: nil)
        modelContext.insert(copy)
        try modelContext.save()
        return info(from: copy)
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `cd Packages/SketchLibrary && swift test`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchLibrary
git commit -m "feat: rename, move, duplicate with subtree repathing (P1-04, P1-05)"
```

---

### Task 8: Favorites and tags

**Files:**
- Create: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryStore+Metadata.swift`
- Test: append to `LibraryStoreTests.swift`

- [ ] **Step 1: Write the failing tests** (append inside `LibraryStoreTests`)

```swift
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
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Packages/SketchLibrary && swift test`
Expected: compile FAILURE.

- [ ] **Step 3: Implement `LibraryStore+Metadata.swift`**

```swift
import Foundation
import SwiftData
import SketchbookFormat

extension LibraryStore {
    // MARK: - Favorites

    public func setNotebookFavorite(id: UUID, _ favorite: Bool) throws {
        let record = try notebookRecord(id: id)
        var pkg = try SketchbookPackage.open(at: packageURL(id: id, folderPath: record.folderPath))
        pkg.manifest.favorite = favorite
        try pkg.writeManifest(touch: false) // favoriting isn't a content edit
        record.favorite = favorite
        try modelContext.save()
    }

    public func setFolderFavorite(path: String, _ favorite: Bool) throws {
        let record = try folderRecord(path: path)
        let sidecarURL = directoryURL(forFolder: path).appendingPathComponent(".folder.json")
        var meta = (try? LibraryJSON.decode(FolderMetadata.self,
                                            from: Data(contentsOf: sidecarURL))) ?? FolderMetadata()
        meta.favorite = favorite
        try LibraryJSON.encode(meta).write(to: sidecarURL, options: .atomic)
        record.favorite = favorite
        try modelContext.save()
    }

    public func favorites() throws -> (folders: [FolderInfo], notebooks: [NotebookInfo]) {
        let folderFD = FetchDescriptor<FolderRecord>(
            predicate: #Predicate { $0.favorite }, sortBy: [SortDescriptor(\.name)])
        let notebookFD = FetchDescriptor<NotebookRecord>(
            predicate: #Predicate { $0.favorite }, sortBy: [SortDescriptor(\.title)])
        return (try modelContext.fetch(folderFD).map {
                    FolderInfo(path: $0.path, name: $0.name, favorite: true)
                },
                try modelContext.fetch(notebookFD).map(info(from:)))
    }

    // MARK: - Tags (derived from notebooks; no separate tag store — spec §3)

    public func setTags(id: UUID, tags: [String]) throws {
        let cleaned = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let record = try notebookRecord(id: id)
        var pkg = try SketchbookPackage.open(at: packageURL(id: id, folderPath: record.folderPath))
        pkg.manifest.tags = cleaned
        try pkg.writeManifest(touch: false)
        record.tags = cleaned
        try modelContext.save()
    }

    public func allTags() throws -> [String] {
        let records = try modelContext.fetch(FetchDescriptor<NotebookRecord>())
        return Array(Set(records.flatMap(\.tags))).sorted()
    }

    public func notebooks(tagged tag: String) throws -> [NotebookInfo] {
        // Array-contains isn't expressible in #Predicate; filter in memory.
        try modelContext.fetch(FetchDescriptor<NotebookRecord>(sortBy: [SortDescriptor(\.title)]))
            .filter { $0.tags.contains(tag) }.map(info(from:))
    }

    public func renameTag(_ old: String, to new: String) throws {
        try retagAll { tags in tags.map { $0 == old ? new : $0 } }
    }

    public func deleteTag(_ tag: String) throws {
        try retagAll { tags in tags.filter { $0 != tag } }
    }

    private func retagAll(_ transform: ([String]) -> [String]) throws {
        for record in try modelContext.fetch(FetchDescriptor<NotebookRecord>()) {
            let newTags = Array(Set(transform(record.tags))).sorted()
            guard newTags != record.tags.sorted() else { continue }
            var pkg = try SketchbookPackage.open(
                at: packageURL(id: record.id, folderPath: record.folderPath))
            pkg.manifest.tags = newTags
            try pkg.writeManifest(touch: false)
            record.tags = newTags
        }
        try modelContext.save()
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `cd Packages/SketchLibrary && swift test`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchLibrary
git commit -m "feat: favorites and tags backed by manifests (P1-06, P1-08)"
```

---

### Task 9: Trash with restore and 30-day auto-empty (P1-04/P1-05 delete model)

**Files:**
- Create: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryStore+Trash.swift`
- Test: append to `LibraryStoreTests.swift`

Trash layout per item: `Trash/<trashID>/` (payload directory containing the
moved item) + `Trash/<trashID>.trashinfo.json`.

- [ ] **Step 1: Write the failing tests** (append inside `LibraryStoreTests`)

```swift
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
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Packages/SketchLibrary && swift test`
Expected: compile FAILURE.

- [ ] **Step 3: Implement `LibraryStore+Trash.swift`**

```swift
import Foundation
import SwiftData
import SketchbookFormat

public struct TrashItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case notebook, folder }
    public var id: UUID
    public var kind: Kind
    public var displayName: String
    public var originalParent: String
    public var trashedAt: Date
}

struct TrashInfo: Codable {
    var kind: TrashItem.Kind
    var payloadName: String     // directory name inside the payload dir
    var displayName: String
    var originalParent: String  // folder path the item lived in
    var trashedAt: Date
}

extension LibraryStore {
    public static let trashRetention: TimeInterval = 30 * 24 * 3600

    public func trashNotebook(id: UUID, now: Date = Date()) throws {
        let record = try notebookRecord(id: id)
        let info = TrashInfo(kind: .notebook,
                             payloadName: "\(id.uuidString).\(SketchbookPackage.fileExtension)",
                             displayName: record.title,
                             originalParent: record.folderPath, trashedAt: now)
        try moveToTrash(itemAt: packageURL(id: id, folderPath: record.folderPath), info: info)
        modelContext.delete(record)
        try modelContext.save()
    }

    public func trashFolder(path: String, now: Date = Date()) throws {
        let record = try folderRecord(path: path)
        let info = TrashInfo(kind: .folder, payloadName: record.name,
                             displayName: record.name,
                             originalParent: record.parentPath, trashedAt: now)
        try moveToTrash(itemAt: directoryURL(forFolder: path), info: info)
        // Drop the whole subtree from the index.
        let prefix = path + "/"
        for r in try modelContext.fetch(FetchDescriptor<FolderRecord>())
        where r.path == path || r.path.hasPrefix(prefix) { modelContext.delete(r) }
        for r in try modelContext.fetch(FetchDescriptor<NotebookRecord>())
        where r.folderPath == path || r.folderPath.hasPrefix(prefix) { modelContext.delete(r) }
        try modelContext.save()
    }

    private func moveToTrash(itemAt sourceURL: URL, info: TrashInfo) throws {
        let trashID = UUID()
        let payloadDir = trashURL.appendingPathComponent(trashID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: payloadDir, withIntermediateDirectories: true)
        try FileManager.default.moveItem(
            at: sourceURL, to: payloadDir.appendingPathComponent(info.payloadName))
        try LibraryJSON.encode(info).write(
            to: trashURL.appendingPathComponent("\(trashID.uuidString).trashinfo.json"),
            options: .atomic)
    }

    /// Scanned from disk on demand; trash has no index records.
    public func trashItems() throws -> [TrashItem] {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil)) ?? []
        return entries.filter { $0.lastPathComponent.hasSuffix(".trashinfo.json") }
            .compactMap { url -> TrashItem? in
                guard let idString = url.lastPathComponent.components(separatedBy: ".").first,
                      let id = UUID(uuidString: idString),
                      let data = try? Data(contentsOf: url),
                      let info = try? LibraryJSON.decode(TrashInfo.self, from: data)
                else { return nil }
                return TrashItem(id: id, kind: info.kind, displayName: info.displayName,
                                 originalParent: info.originalParent, trashedAt: info.trashedAt)
            }
            .sorted { $0.trashedAt > $1.trashedAt }
    }

    public func restore(trashID: UUID) throws {
        let infoURL = trashURL.appendingPathComponent("\(trashID.uuidString).trashinfo.json")
        let info = try LibraryJSON.decode(TrashInfo.self, from: Data(contentsOf: infoURL))
        let payload = trashURL.appendingPathComponent(trashID.uuidString, isDirectory: true)
            .appendingPathComponent(info.payloadName)
        // Recreate missing ancestors (also re-registers them in the index).
        var parent = ""
        for component in info.originalParent.split(separator: "/").map(String.init) {
            let next = parent.isEmpty ? component : "\(parent)/\(component)"
            if !FileManager.default.fileExists(atPath: directoryURL(forFolder: next).path) {
                _ = try createFolder(named: component, in: parent)
            }
            parent = next
        }
        var destination = directoryURL(forFolder: info.originalParent)
            .appendingPathComponent(info.payloadName)
        if info.kind == .folder {
            let name = availableFolderName(info.payloadName, in: info.originalParent)
            destination = directoryURL(forFolder: info.originalParent).appendingPathComponent(name)
        }
        try FileManager.default.moveItem(at: payload, to: destination)
        try deleteTrashEntry(trashID)
        try reindex(restoredAt: destination, kind: info.kind, parent: info.originalParent)
    }

    public func deletePermanently(trashID: UUID) throws {
        try deleteTrashEntry(trashID)
    }

    public func emptyExpired(now: Date = Date()) throws {
        for item in try trashItems() where now.timeIntervalSince(item.trashedAt) > Self.trashRetention {
            try deleteTrashEntry(item.id)
        }
    }

    private func deleteTrashEntry(_ trashID: UUID) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: trashURL.appendingPathComponent(trashID.uuidString, isDirectory: true))
        try? fm.removeItem(at: trashURL.appendingPathComponent("\(trashID.uuidString).trashinfo.json"))
    }

    /// Re-add restored item(s) to the index by reading them back from disk.
    private func reindex(restoredAt url: URL, kind: TrashItem.Kind, parent: String) throws {
        switch kind {
        case .notebook:
            let pkg = try SketchbookPackage.open(at: url)
            let m = pkg.manifest
            modelContext.insert(NotebookRecord(id: m.id, title: m.title, folderPath: parent,
                                               tags: m.tags, favorite: m.favorite, cover: m.cover,
                                               modifiedAt: m.modifiedAt, lastOpenedAt: m.lastOpenedAt))
            try modelContext.save()
        case .folder:
            let name = url.lastPathComponent
            let path = parent.isEmpty ? name : "\(parent)/\(name)"
            try indexSubtree(at: url, folderPath: path) // defined in Task 10's scanner
        }
    }
}
```

The folder branch of `reindex` calls `indexSubtree(at:folderPath:)`, which Task
10 implements. To keep this task green on its own, add this temporary version
at the bottom of `LibraryStore+Trash.swift` (Task 10 moves it to the scanner
file and generalizes it):

```swift
extension LibraryStore {
    /// Walks a folder directory and inserts records for it and everything below.
    func indexSubtree(at url: URL, folderPath: String) throws {
        let sidecar = url.appendingPathComponent(".folder.json")
        let meta = (try? LibraryJSON.decode(FolderMetadata.self,
                                            from: Data(contentsOf: sidecar))) ?? FolderMetadata()
        modelContext.insert(FolderRecord(path: folderPath, favorite: meta.favorite))
        let children = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for child in children {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            if child.pathExtension == SketchbookPackage.fileExtension {
                if let pkg = try? SketchbookPackage.open(at: child) {
                    let m = pkg.manifest
                    modelContext.insert(NotebookRecord(
                        id: m.id, title: m.title, folderPath: folderPath, tags: m.tags,
                        favorite: m.favorite, cover: m.cover, modifiedAt: m.modifiedAt,
                        lastOpenedAt: m.lastOpenedAt))
                }
            } else {
                try indexSubtree(at: child,
                                 folderPath: folderPath.isEmpty ? child.lastPathComponent
                                                               : "\(folderPath)/\(child.lastPathComponent)")
            }
        }
        try modelContext.save()
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `cd Packages/SketchLibrary && swift test`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchLibrary
git commit -m "feat: trash with restore and 30-day auto-empty"
```

---

### Task 10: Scanner — rebuild, drift check, corrupt-manifest quarantine

**Files:**
- Create: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryScanner.swift`
- Modify: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryStore+Trash.swift` (delete the temporary `indexSubtree` extension at the bottom — it moves here)
- Modify: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryStore.swift` (bootstrap calls reconcile)
- Test: `Packages/SketchLibrary/Tests/SketchLibraryTests/ScannerTests.swift`

- [ ] **Step 1: Write the failing tests**

`ScannerTests.swift`:
```swift
import XCTest
import SwiftData
@testable import SketchLibrary
import SketchbookFormat

@MainActor
final class ScannerTests: XCTestCase {
    var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testRebuildEqualsIncrementallyBuiltIndex() async throws {
        // Build a library through the normal API…
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        _ = try await store.createFolder(named: "Uni", in: "")
        _ = try await store.createFolder(named: "Calc", in: "Uni")
        let nb = try await store.createNotebook(titled: "N", in: "Uni/Calc",
                                                paper: LibraryStoreTests.defaultPaper, cover: "red")
        try await store.setTags(id: nb.id, tags: ["exam"])
        try await store.setNotebookFavorite(id: nb.id, true)

        // …then point a brand-new store (fresh in-memory index) at the same disk.
        let fresh = try LibraryStoreTests.makeStore(root: root)
        try await fresh.bootstrap()  // empty index + files on disk = rebuild

        let rootFolders = try await fresh.folders(in: "")
        XCTAssertEqual(rootFolders.map(\.path), ["Uni"])
        let subFolders = try await fresh.folders(in: "Uni")
        XCTAssertEqual(subFolders.map(\.path), ["Uni/Calc"])
        let rebuilt = try await fresh.notebooks(in: "Uni/Calc")
        XCTAssertEqual(rebuilt.map(\.id), [nb.id])
        XCTAssertEqual(rebuilt[0].tags, ["exam"])
        XCTAssertTrue(rebuilt[0].favorite)
    }

    func testDriftDetectionTriggersReconcile() async throws {
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        _ = try await store.createNotebook(titled: "Mine", in: "",
                                           paper: LibraryStoreTests.defaultPaper, cover: "red")
        // Simulate external mutation: drop a package onto disk behind the index's back.
        _ = try SketchbookPackage.create(in: root.appendingPathComponent("Library"),
                                         title: "Alien", paper: LibraryStoreTests.defaultPaper,
                                         cover: "blue")
        try await store.reconcile()
        let titles = try await store.notebooks(in: "").map(\.title).sorted()
        XCTAssertEqual(titles, ["Alien", "Mine"])
    }

    func testCorruptManifestSurfacesAsNeedsRepair() async throws {
        let store = try LibraryStoreTests.makeStore(root: root)
        try await store.bootstrap()
        let pkg = try SketchbookPackage.create(in: root.appendingPathComponent("Library"),
                                               title: "OK", paper: LibraryStoreTests.defaultPaper,
                                               cover: "red")
        try Data("garbage".utf8).write(to: pkg.url.appendingPathComponent("manifest.json"))
        try await store.reconcile()
        let indexed = try await store.notebooks(in: "")
        XCTAssertEqual(indexed, [])                       // not silently indexed…
        let damaged = await store.damagedPackages()       // (non-throwing)
        XCTAssertEqual(damaged.count, 1)                  // …but surfaced (spec §6)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Packages/SketchLibrary && swift test`
Expected: compile FAILURE (`reconcile`, `damagedPackages` not defined).

- [ ] **Step 3: Implement `LibraryScanner.swift` and wire bootstrap**

`LibraryScanner.swift` (move `indexSubtree` here from the trash file, generalized with damage tracking):
```swift
import Foundation
import SwiftData
import SketchbookFormat

public struct DamagedPackage: Identifiable, Equatable, Sendable {
    public var id: String { relativePath }
    public var relativePath: String   // relative to Library/
    public var reason: String
}

extension LibraryStore {
    /// Disk is truth. Compares the set of folder paths and notebook IDs on
    /// disk with the index; any mismatch rebuilds the index from disk.
    /// Cheap when in sync: one directory walk, no manifest parsing.
    public func reconcile() throws {
        let (diskFolders, diskNotebookIDs) = try scanPaths()
        let indexFolders = Set(try modelContext.fetch(FetchDescriptor<FolderRecord>()).map(\.path))
        let indexNotebooks = Set(try modelContext.fetch(FetchDescriptor<NotebookRecord>()).map(\.id))
        if diskFolders != indexFolders || diskNotebookIDs != indexNotebooks {
            try rebuildIndex()
        }
    }

    /// Drops all records and re-walks `Library/`, parsing every manifest.
    public func rebuildIndex() throws {
        try modelContext.delete(model: FolderRecord.self)
        try modelContext.delete(model: NotebookRecord.self)
        damaged = []
        try indexSubtree(at: libraryURL, folderPath: "")
    }

    public func damagedPackages() -> [DamagedPackage] { damaged }

    /// Fast walk collecting folder paths + notebook UUIDs (no manifest I/O).
    private func scanPaths() throws -> (folders: Set<String>, notebooks: Set<UUID>) {
        var folders: Set<String> = []
        var notebooks: Set<UUID> = []
        func walk(_ url: URL, path: String) throws {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for child in children {
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir else { continue }
                if child.pathExtension == SketchbookPackage.fileExtension {
                    if let id = UUID(uuidString: child.deletingPathExtension().lastPathComponent) {
                        notebooks.insert(id)
                    }
                } else {
                    let childPath = path.isEmpty ? child.lastPathComponent
                                                 : "\(path)/\(child.lastPathComponent)"
                    folders.insert(childPath)
                    try walk(child, path: childPath)
                }
            }
        }
        try walk(libraryURL, path: "")
        return (folders, notebooks)
    }

    /// Walks a directory inserting records for everything below it.
    /// Corrupt packages are recorded in `damaged`, never silently indexed.
    func indexSubtree(at url: URL, folderPath: String) throws {
        if !folderPath.isEmpty {
            let sidecar = url.appendingPathComponent(".folder.json")
            let meta = (try? LibraryJSON.decode(FolderMetadata.self,
                                                from: Data(contentsOf: sidecar))) ?? FolderMetadata()
            modelContext.insert(FolderRecord(path: folderPath, favorite: meta.favorite))
        }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for child in children {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            if child.pathExtension == SketchbookPackage.fileExtension {
                do {
                    let m = try SketchbookPackage.open(at: child).manifest
                    modelContext.insert(NotebookRecord(
                        id: m.id, title: m.title, folderPath: folderPath, tags: m.tags,
                        favorite: m.favorite, cover: m.cover, modifiedAt: m.modifiedAt,
                        lastOpenedAt: m.lastOpenedAt))
                } catch {
                    let rel = folderPath.isEmpty ? child.lastPathComponent
                                                 : "\(folderPath)/\(child.lastPathComponent)"
                    damaged.append(DamagedPackage(relativePath: rel, reason: "\(error)"))
                }
            } else {
                let childPath = folderPath.isEmpty ? child.lastPathComponent
                                                   : "\(folderPath)/\(child.lastPathComponent)"
                try indexSubtree(at: child, folderPath: childPath)
            }
        }
        try modelContext.save()
    }
}
```

In `LibraryStore.swift`, add the `damaged` storage next to `rootURL` and call
reconcile from bootstrap:
```swift
    var damaged: [DamagedPackage] = []
```
and change the end of `bootstrap()`:
```swift
    public func bootstrap() throws {
        let fm = FileManager.default
        for url in [libraryURL, trashURL, templatesURL] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try reconcile()
        try emptyExpired()
    }
```

In `LibraryStore+Trash.swift`, delete the temporary `extension LibraryStore { func indexSubtree... }` block added in Task 9 (the scanner's version replaces it; the trash file's `reindex` now calls the scanner's `indexSubtree`, which skips the sidecar/record insert for `folderPath` — so in `reindex`'s `.folder` branch, insert the folder record first, mirroring what `restore` needs):
```swift
        case .folder:
            let name = url.lastPathComponent
            let path = parent.isEmpty ? name : "\(parent)/\(name)"
            let sidecar = url.appendingPathComponent(".folder.json")
            let meta = (try? LibraryJSON.decode(FolderMetadata.self,
                                                from: Data(contentsOf: sidecar))) ?? FolderMetadata()
            modelContext.insert(FolderRecord(path: path, favorite: meta.favorite))
            try indexSubtree(at: url, folderPath: path)
```
Wait — `indexSubtree(at:folderPath:)` with a non-empty `folderPath` inserts the
folder record itself (see its first lines), so the explicit insert above would
duplicate it. Keep `reindex`'s folder branch as exactly:
```swift
        case .folder:
            let name = url.lastPathComponent
            let path = parent.isEmpty ? name : "\(parent)/\(name)"
            try indexSubtree(at: url, folderPath: path)
```

- [ ] **Step 4: Run to verify pass**

Run: `cd Packages/SketchLibrary && swift test`
Expected: ALL tests pass — including every earlier task's tests (bootstrap now reconciles; in-memory index starts empty so first bootstrap is a no-op rebuild).

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchLibrary
git commit -m "feat: index rebuild, drift reconcile, corrupt-package quarantine (spec 3, 6)"
```

---

### Task 11: Recents, search, mark-opened

**Files:**
- Create: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryStore+Search.swift`
- Test: append to `LibraryStoreTests.swift`

- [ ] **Step 1: Write the failing tests** (append inside `LibraryStoreTests`)

```swift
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
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Packages/SketchLibrary && swift test`
Expected: compile FAILURE.

- [ ] **Step 3: Implement `LibraryStore+Search.swift`**

```swift
import Foundation
import SwiftData
import SketchbookFormat

public struct SearchResults: Equatable, Sendable {
    public var folders: [FolderInfo]
    public var notebooks: [NotebookInfo]
    public init(folders: [FolderInfo], notebooks: [NotebookInfo]) {
        self.folders = folders
        self.notebooks = notebooks
    }
}

extension LibraryStore {
    public func markOpened(id: UUID, now: Date = Date()) throws {
        let record = try notebookRecord(id: id)
        var pkg = try SketchbookPackage.open(at: packageURL(id: id, folderPath: record.folderPath))
        pkg.manifest.lastOpenedAt = now
        try pkg.writeManifest(touch: false)
        record.lastOpenedAt = now
        try modelContext.save()
    }

    public func recents(limit: Int) throws -> [NotebookInfo] {
        var fd = FetchDescriptor<NotebookRecord>(
            predicate: #Predicate { $0.lastOpenedAt != nil },
            sortBy: [SortDescriptor(\.lastOpenedAt, order: .reverse)])
        fd.fetchLimit = limit
        return try modelContext.fetch(fd).map(info(from:))
    }

    /// Title + tag search (P1-13). Case/diacritic-insensitive substring match.
    /// The Phase 6 search engine replaces this.
    public func search(_ query: String) throws -> SearchResults {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return SearchResults(folders: [], notebooks: []) }
        func matches(_ s: String) -> Bool {
            s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        let folders = try modelContext.fetch(
            FetchDescriptor<FolderRecord>(sortBy: [SortDescriptor(\.name)]))
            .filter { matches($0.name) }
            .map { FolderInfo(path: $0.path, name: $0.name, favorite: $0.favorite) }
        let notebooks = try modelContext.fetch(
            FetchDescriptor<NotebookRecord>(sortBy: [SortDescriptor(\.title)]))
            .filter { record in matches(record.title) || record.tags.contains(where: matches) }
            .map(info(from:))
        return SearchResults(folders: folders, notebooks: notebooks)
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `cd Packages/SketchLibrary && swift test`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchLibrary
git commit -m "feat: recents, mark-opened, title+tag search (P1-07, P1-13)"
```

---

### Task 12: Custom paper templates store (P1-10)

**Files:**
- Create: `Packages/SketchLibrary/Sources/SketchLibrary/LibraryStore+Templates.swift`
- Test: append to `LibraryStoreTests.swift`

- [ ] **Step 1: Write the failing tests** (append inside `LibraryStoreTests`)

```swift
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
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Packages/SketchLibrary && swift test`
Expected: compile FAILURE (`importTemplate`, `customTemplate:` parameter not defined).

- [ ] **Step 3: Implement `LibraryStore+Templates.swift`**

```swift
import Foundation
import SketchbookFormat

public struct TemplateInfo: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var fileName: String   // "<uuid>.<ext>" inside Templates/
}

extension LibraryStore {
    private var templatesIndexURL: URL {
        templatesURL.appendingPathComponent("templates.json")
    }

    public func templates() throws -> [TemplateInfo] {
        guard let data = try? Data(contentsOf: templatesIndexURL) else { return [] }
        return try LibraryJSON.decode([TemplateInfo].self, from: data)
    }

    /// Copies an image/PDF the user picked into Templates/ (P1-10).
    public func importTemplate(from sourceURL: URL, named name: String) throws -> TemplateInfo {
        let id = UUID()
        let fileName = "\(id.uuidString).\(sourceURL.pathExtension.lowercased())"
        try FileManager.default.copyItem(at: sourceURL,
                                         to: templatesURL.appendingPathComponent(fileName))
        var all = try templates()
        let info = TemplateInfo(id: id, name: name, fileName: fileName)
        all.append(info)
        try LibraryJSON.encode(all).write(to: templatesIndexURL, options: .atomic)
        return info
    }

    public func deleteTemplate(id: UUID) throws {
        var all = try templates()
        guard let idx = all.firstIndex(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(
            at: templatesURL.appendingPathComponent(all[idx].fileName))
        all.remove(at: idx)
        try LibraryJSON.encode(all).write(to: templatesIndexURL, options: .atomic)
    }

    public func templateFileURL(_ info: TemplateInfo) -> URL {
        templatesURL.appendingPathComponent(info.fileName)
    }

    /// Notebook creation with a custom paper template: the template file is
    /// copied into the package's assets/ and referenced relatively.
    public func createNotebook(titled title: String, in folderPath: String, paper: PaperSpec,
                               cover: String, customTemplate templateID: UUID?) throws -> NotebookInfo {
        var nb = try createNotebook(titled: title, in: folderPath, paper: paper, cover: cover)
        guard let templateID,
              let template = try templates().first(where: { $0.id == templateID }) else { return nb }
        let pkgURL = packageURL(id: nb.id, folderPath: folderPath)
        var pkg = try SketchbookPackage.open(at: pkgURL)
        let assetName = "paper-\(template.fileName)"
        try FileManager.default.copyItem(at: templateFileURL(template),
                                         to: pkg.assetsURL.appendingPathComponent(assetName))
        pkg.manifest.paper.template = .custom
        pkg.manifest.paper.customRef = "assets/\(assetName)"
        try pkg.writeManifest(touch: false)
        nb.title = pkg.manifest.title
        return nb
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `cd Packages/SketchLibrary && swift test`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchLibrary
git commit -m "feat: custom paper templates - import, list, embed in package (P1-10)"
```

---

### Task 13: App wiring — AppModel, paper rendering, navigation shell

UI tasks (13–17) are verified by building, then exercised end-to-end by the UI
test in Task 18. After each UI task: build must succeed, then commit.

**Files:**
- Create: `App/AppModel.swift`
- Create: `App/Paper/PaperCanvasView.swift`
- Create: `App/Library/LibraryView.swift`
- Create: `App/Library/SidebarView.swift`
- Modify: `App/SketchApp.swift`
- Delete: `App/LibraryPlaceholderView.swift`

- [ ] **Step 1: Implement `App/AppModel.swift`**

```swift
import Foundation
import SwiftData
import SwiftUI
import SketchLibrary
import SketchbookFormat

/// What the sidebar can select.
enum SidebarItem: Hashable {
    case recents
    case favorites
    case trash
    case folder(String)   // relative path; "" = library root
    case tag(String)
}

/// MainActor snapshot of the library for SwiftUI. All reads/mutations go
/// through `store`; views call the async methods and the model re-snapshots.
@MainActor
@Observable
final class AppModel {
    let store: LibraryStore

    var selection: SidebarItem? = .folder("")
    var rootFolders: [FolderInfo] = []
    var allTags: [String] = []
    var damaged: [DamagedPackage] = []

    init() {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = appSupport.appendingPathComponent("SketchSketchSketch", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try! ModelContainer(
            for: NotebookRecord.self, FolderRecord.self,
            configurations: ModelConfiguration(url: root.appendingPathComponent("index.sqlite")))
        store = LibraryStore(rootURL: root, modelContainer: container)
    }

    func start() async {
        try? await store.bootstrap()
        await refreshSidebar()
        damaged = await store.damagedPackages()
    }

    func refreshSidebar() async {
        rootFolders = (try? await store.folders(in: "")) ?? []
        allTags = (try? await store.allTags()) ?? []
    }
}
```

- [ ] **Step 2: Implement `App/Paper/PaperCanvasView.swift`**

```swift
import SwiftUI
import SketchbookFormat

/// Draws a paper template at any scale. Used by the page placeholder (P1-14)
/// and notebook thumbnails. Adapts line colors to dark mode (X-06).
struct PaperCanvasView: View {
    let paper: PaperSpec
    var customImage: UIImage? = nil   // resolved by the caller for .custom

    @Environment(\.colorScheme) private var colorScheme

    private var paperColor: Color {
        colorScheme == .dark ? Color(white: 0.12) : .white
    }
    private var lineColor: Color {
        colorScheme == .dark ? Color(white: 0.30) : Color(red: 0.75, green: 0.82, blue: 0.92)
    }

    var body: some View {
        Canvas { context, canvasSize in
            let pageSize = paper.renderSize
            let scale = min(canvasSize.width / pageSize.width,
                            canvasSize.height / pageSize.height)
            context.scaleBy(x: scale, y: scale)
            context.fill(Path(CGRect(origin: .zero, size: pageSize)), with: .color(paperColor))

            switch paper.template {
            case .blank, .custom:
                break
            case .ruled:
                var path = Path()
                for y in PaperGeometry.ruledLineYs(in: pageSize) {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: pageSize.width, y: y))
                }
                context.stroke(path, with: .color(lineColor), lineWidth: 0.7)
            case .grid:
                var path = Path()
                let (xs, ys) = PaperGeometry.gridLines(in: pageSize)
                for x in xs {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: pageSize.height))
                }
                for y in ys {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: pageSize.width, y: y))
                }
                context.stroke(path, with: .color(lineColor), lineWidth: 0.5)
            case .dotted:
                var path = Path()
                for dot in PaperGeometry.dotPositions(in: pageSize) {
                    path.addEllipse(in: CGRect(x: dot.x - PaperGeometry.dotRadius,
                                               y: dot.y - PaperGeometry.dotRadius,
                                               width: PaperGeometry.dotRadius * 2,
                                               height: PaperGeometry.dotRadius * 2))
                }
                context.fill(path, with: .color(lineColor))
            }

            if paper.template == .custom, let cgImage = customImage?.cgImage {
                context.draw(Image(decorative: cgImage, scale: 1),
                             in: CGRect(origin: .zero, size: pageSize))
            }
        }
        .aspectRatio(paper.renderSize.width / paper.renderSize.height, contentMode: .fit)
    }
}
```

- [ ] **Step 3: Implement sidebar and split view**

`App/Library/SidebarView.swift`:
```swift
import SwiftUI
import SketchLibrary

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section {
                Label("All Notebooks", systemImage: "books.vertical")
                    .tag(SidebarItem.folder(""))
                Label("Recents", systemImage: "clock").tag(SidebarItem.recents)
                Label("Favorites", systemImage: "star").tag(SidebarItem.favorites)
                Label("Trash", systemImage: "trash").tag(SidebarItem.trash)
            }
            Section("Folders") {
                ForEach(model.rootFolders) { folder in
                    FolderTreeRow(folder: folder)
                }
            }
            if !model.allTags.isEmpty {
                Section("Tags") {
                    ForEach(model.allTags, id: \.self) { tag in
                        Label(tag, systemImage: "tag").tag(SidebarItem.tag(tag))
                    }
                }
            }
        }
        .navigationTitle("Library")
        .toolbar {
            // Last-resort recovery action (spec §6)
            ToolbarItem(placement: .secondaryAction) {
                Button("Rebuild Library Index", systemImage: "arrow.clockwise") {
                    Task {
                        try? await model.store.rebuildIndex()
                        await model.refreshSidebar()
                    }
                }
            }
        }
    }
}

/// One sidebar folder row that lazily discloses its subfolders.
struct FolderTreeRow: View {
    @Environment(AppModel.self) private var model
    let folder: FolderInfo
    @State private var children: [FolderInfo] = []
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(children) { child in
                FolderTreeRow(folder: child)
            }
        } label: {
            Label(folder.name, systemImage: "folder").tag(SidebarItem.folder(folder.path))
        }
        .task(id: expanded) {
            if expanded { children = (try? await model.store.folders(in: folder.path)) ?? [] }
        }
    }
}
```

`App/Library/LibraryView.swift`:
```swift
import SwiftUI
import SketchLibrary

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            switch model.selection {
            case .folder(let path):
                FolderContentView(folderPath: path)
            case .recents:
                FolderContentView(mode: .recents)
            case .favorites:
                FolderContentView(mode: .favorites)
            case .tag(let tag):
                FolderContentView(mode: .tag(tag))
            case .trash:
                TrashView()
            case nil:
                ContentUnavailableView("Select a folder", systemImage: "folder")
            }
        }
        .task { await model.start() }
        .alert("Some notebooks need repair",
               isPresented: .constant(!model.damaged.isEmpty)) {
            Button("OK") { model.damaged = [] }
        } message: {
            Text("\(model.damaged.count) notebook(s) could not be read. They remain on disk untouched.")
        }
    }
}
```

(`FolderContentView` and `TrashView` arrive in Tasks 14 and 16. To keep this
task building, add temporary stubs in `LibraryView.swift` — Task 14/16 delete
them:)
```swift
struct FolderContentView: View {
    enum Mode: Equatable { case folder, recents, favorites, tag(String) }
    var folderPath: String = ""
    var mode: Mode = .folder
    var body: some View { Text("Content: \(folderPath)") }
}

struct TrashView: View {
    var body: some View { Text("Trash") }
}
```

- [ ] **Step 4: Update `App/SketchApp.swift`, delete the placeholder view**

```swift
import SwiftUI

@main
struct SketchApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(model)
        }
    }
}
```

Run: `rm App/LibraryPlaceholderView.swift`

Also update `UITests/SketchUITests.swift` — the launch assert text changed:
```swift
import XCTest

final class SketchUITests: XCTestCase {
    func testAppLaunches() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Library"].waitForExistence(timeout: 5))
    }
}
```

- [ ] **Step 5: Build**

Run: `xcodegen generate && xcodebuild -project SketchSketchSketch.xcodeproj -scheme SketchSketchSketch -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' build`
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 6: Commit**

```bash
git add App UITests
git rm --cached App/LibraryPlaceholderView.swift 2>/dev/null || true
git commit -m "feat: app shell - sidebar+grid navigation, paper rendering (P1-03, P1-09)"
```

---

### Task 14: Folder content grid + new notebook/folder creation

**Files:**
- Create: `App/Library/FolderContentView.swift` (replaces the stub in `LibraryView.swift` — delete the stub)
- Create: `App/Library/NotebookCell.swift`
- Create: `App/Library/NewNotebookSheet.swift`

- [ ] **Step 1: Implement `App/Library/NotebookCell.swift`**

```swift
import SwiftUI
import SketchLibrary

let coverPalette: [String: Color] = [
    "red": Color(red: 0.75, green: 0.33, blue: 0.25),
    "blue": Color(red: 0.25, green: 0.43, blue: 0.75),
    "green": Color(red: 0.25, green: 0.63, blue: 0.37),
    "yellow": Color(red: 0.85, green: 0.65, blue: 0.13),
    "purple": Color(red: 0.55, green: 0.35, blue: 0.75),
    "gray": Color(white: 0.45),
]

struct NotebookCell: View {
    let notebook: NotebookInfo

    var body: some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 8)
                .fill(coverPalette[notebook.cover] ?? .gray)
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if notebook.favorite {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    Text(notebook.title)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .padding(8)
                }
            Text(notebook.title)
                .font(.caption)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Notebook \(notebook.title)\(notebook.favorite ? ", favorite" : "")")
    }
}

struct FolderCell: View {
    let folder: FolderInfo

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: folder.favorite ? "folder.fill.badge.person.crop" : "folder.fill")
                .resizable().scaledToFit()
                .foregroundStyle(.blue.opacity(0.7))
                .aspectRatio(3 / 4, contentMode: .fit)
                .padding(12)
            Text(folder.name)
                .font(.caption)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Folder \(folder.name)")
    }
}
```

- [ ] **Step 2: Implement `App/Library/FolderContentView.swift`** (delete the stubs for `FolderContentView` from `LibraryView.swift`)

```swift
import SwiftUI
import SketchLibrary
import SketchbookFormat

struct FolderContentView: View {
    enum Mode: Equatable { case folder, recents, favorites, tag(String) }

    @Environment(AppModel.self) private var model
    var folderPath: String = ""
    var mode: Mode = .folder

    @State private var folders: [FolderInfo] = []
    @State private var notebooks: [NotebookInfo] = []
    @State private var searchText = ""
    @State private var showNewNotebook = false
    @State private var newFolderName = ""
    @State private var showNewFolder = false

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 20)]

    var title: String {
        switch mode {
        case .folder: folderPath.isEmpty ? "All Notebooks"
                                         : (folderPath as NSString).lastPathComponent
        case .recents: "Recents"
        case .favorites: "Favorites"
        case .tag(let tag): "#\(tag)"
        }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(folders) { folder in
                    FolderCell(folder: folder)
                        .onTapGesture { model.selection = .folder(folder.path) }
                        .itemContextMenu(folder: folder, reload: reload)
                        .dropDestination(for: String.self) { ids, _ in
                            Task { await drop(ids: ids, into: folder.path) }
                            return true
                        }
                }
                ForEach(notebooks) { notebook in
                    NavigationLink(value: notebook) {
                        NotebookCell(notebook: notebook)
                    }
                    .buttonStyle(.plain)
                    .draggable(notebook.id.uuidString)
                    .itemContextMenu(notebook: notebook, reload: reload)
                }
            }
            .padding(20)
        }
        .navigationTitle(title)
        .navigationDestination(for: NotebookInfo.self) { notebook in
            PagePlaceholderView(notebookID: notebook.id)
        }
        .searchable(text: $searchText, prompt: "Titles and tags")
        .toolbar {
            if mode == .folder {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("New Notebook", systemImage: "book.closed") {
                            showNewNotebook = true
                        }
                        Button("New Folder", systemImage: "folder.badge.plus") {
                            showNewFolder = true
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .accessibilityIdentifier("addMenu")
                }
            }
        }
        .sheet(isPresented: $showNewNotebook) {
            NewNotebookSheet(folderPath: folderPath) { await reload() }
        }
        .alert("New Folder", isPresented: $showNewFolder) {
            TextField("Name", text: $newFolderName)
            Button("Create") {
                Task {
                    _ = try? await model.store.createFolder(named: newFolderName, in: folderPath)
                    newFolderName = ""
                    await reload()
                    await model.refreshSidebar()
                }
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        }
        .task(id: TaskKey(mode: mode, folderPath: folderPath, search: searchText)) {
            await reload()
        }
    }

    private struct TaskKey: Equatable {
        let mode: Mode
        let folderPath: String
        let search: String
    }

    @MainActor
    func reload() async {
        if !searchText.isEmpty {
            let results = (try? await model.store.search(searchText))
                ?? SearchResults(folders: [], notebooks: [])
            folders = results.folders
            notebooks = results.notebooks
            return
        }
        switch mode {
        case .folder:
            folders = (try? await model.store.folders(in: folderPath)) ?? []
            notebooks = (try? await model.store.notebooks(in: folderPath)) ?? []
        case .recents:
            folders = []
            notebooks = (try? await model.store.recents(limit: 30)) ?? []
        case .favorites:
            let favs = (try? await model.store.favorites()) ?? (folders: [], notebooks: [])
            folders = favs.folders
            notebooks = favs.notebooks
        case .tag(let tag):
            folders = []
            notebooks = (try? await model.store.notebooks(tagged: tag)) ?? []
        }
    }

    func drop(ids: [String], into destination: String) async {
        for idString in ids {
            guard let id = UUID(uuidString: idString) else { continue }
            try? await model.store.moveNotebook(id: id, toFolder: destination)
        }
        await reload()
    }
}
```

(`itemContextMenu` and `PagePlaceholderView` come in Tasks 15 and 17. Add
temporary inert versions so this task builds — Task 15/17 replace them:)
```swift
extension View {
    func itemContextMenu(folder: FolderInfo, reload: @escaping () async -> Void) -> some View { self }
    func itemContextMenu(notebook: NotebookInfo, reload: @escaping () async -> Void) -> some View { self }
}

struct PagePlaceholderView: View {
    let notebookID: UUID
    var body: some View { Text("Page") }
}
```

`NotebookInfo` needs `Hashable` for `NavigationLink(value:)`/`navigationDestination` — add conformance in `Packages/SketchLibrary/Sources/SketchLibrary/LibraryItems.swift`:
```swift
public struct NotebookInfo: Identifiable, Equatable, Hashable, Sendable {
```

- [ ] **Step 3: Implement `App/Library/NewNotebookSheet.swift`**

```swift
import SwiftUI
import SketchLibrary
import SketchbookFormat
import UniformTypeIdentifiers

struct NewNotebookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderPath: String
    let onCreate: () async -> Void

    @State private var title = ""
    @State private var cover = "red"
    @State private var template: PaperTemplate = .ruled
    @State private var size: PageSize = .a4
    @State private var orientation: PageOrientation = .portrait
    @State private var customTemplates: [TemplateInfo] = []
    @State private var selectedCustom: TemplateInfo?
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") {
                    TextField("Notebook title", text: $title)
                        .accessibilityIdentifier("notebookTitleField")
                }
                Section("Cover") {
                    HStack(spacing: 12) {
                        ForEach(coverPalette.keys.sorted(), id: \.self) { key in
                            Circle()
                                .fill(coverPalette[key]!)
                                .frame(width: 36, height: 36)
                                .overlay {
                                    if cover == key {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.white)
                                    }
                                }
                                .onTapGesture { cover = key }
                                .accessibilityLabel("\(key) cover")
                                .accessibilityAddTraits(cover == key ? [.isSelected] : [])
                        }
                    }
                }
                Section("Paper") {
                    Picker("Template", selection: $template) {
                        Text("Blank").tag(PaperTemplate.blank)
                        Text("Ruled").tag(PaperTemplate.ruled)
                        Text("Grid").tag(PaperTemplate.grid)
                        Text("Dotted").tag(PaperTemplate.dotted)
                        Text("Custom").tag(PaperTemplate.custom)
                    }
                    if template == .custom {
                        Picker("Custom paper", selection: $selectedCustom) {
                            Text("Choose…").tag(nil as TemplateInfo?)
                            ForEach(customTemplates) { t in
                                Text(t.name).tag(t as TemplateInfo?)
                            }
                        }
                        Button("Import image or PDF…") { showImporter = true }
                    }
                    Picker("Size", selection: $size) {
                        Text("A4").tag(PageSize.a4)
                        Text("US Letter").tag(PageSize.letter)
                    }
                    Picker("Orientation", selection: $orientation) {
                        Text("Portrait").tag(PageOrientation.portrait)
                        Text("Landscape").tag(PageOrientation.landscape)
                    }
                    PaperCanvasView(paper: PaperSpec(template: template == .custom ? .blank : template,
                                                     size: size, orientation: orientation))
                        .frame(height: 160)
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("New Notebook")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { Task { await create() } }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty
                                  || (template == .custom && selectedCustom == nil))
                        .accessibilityIdentifier("createNotebookButton")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.image, .pdf]) { result in
                guard case .success(let url) = result else { return }
                Task {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    let name = url.deletingPathExtension().lastPathComponent
                    if let imported = try? await model.store.importTemplate(from: url, named: name) {
                        customTemplates = (try? await model.store.templates()) ?? []
                        selectedCustom = imported
                    }
                }
            }
            .task { customTemplates = (try? await model.store.templates()) ?? [] }
        }
    }

    func create() async {
        let paper = PaperSpec(template: template, size: size, orientation: orientation)
        _ = try? await model.store.createNotebook(titled: title, in: folderPath, paper: paper,
                                                  cover: cover, customTemplate: selectedCustom?.id)
        await onCreate()
        dismiss()
    }
}
```

`TemplateInfo` needs `Hashable` for `Picker` tags — add conformance in `LibraryStore+Templates.swift`:
```swift
public struct TemplateInfo: Identifiable, Equatable, Hashable, Codable, Sendable {
```

- [ ] **Step 4: Build**

Run: `cd Packages/SketchLibrary && swift test && cd ../.. && xcodegen generate && xcodebuild -project SketchSketchSketch.xcodeproj -scheme SketchSketchSketch -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' build`
Expected: package tests pass, `BUILD SUCCEEDED`.

- [ ] **Step 5: Commit**

```bash
git add App Packages
git commit -m "feat: notebook grid, creation sheet with covers/paper/size/orientation (P1-03, P1-05, P1-09..P1-12)"
```

---

### Task 15: Context menus — rename, move, duplicate, favorite, tags, delete

**Files:**
- Create: `App/Library/ItemContextMenu.swift` (replaces the inert `itemContextMenu` extension in `FolderContentView.swift` — delete it)
- Create: `App/Library/MoveSheet.swift`
- Create: `App/Library/TagEditorSheet.swift`

- [ ] **Step 1: Implement `App/Library/ItemContextMenu.swift`**

```swift
import SwiftUI
import SketchLibrary

struct NotebookContextMenu: ViewModifier {
    @Environment(AppModel.self) private var model
    let notebook: NotebookInfo
    let reload: () async -> Void

    @State private var showRename = false
    @State private var newTitle = ""
    @State private var showMove = false
    @State private var showTags = false
    @State private var confirmDelete = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("Rename", systemImage: "pencil") {
                    newTitle = notebook.title
                    showRename = true
                }
                Button("Move…", systemImage: "folder") { showMove = true }
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    Task {
                        _ = try? await model.store.duplicateNotebook(id: notebook.id)
                        await reload()
                    }
                }
                Button(notebook.favorite ? "Unfavorite" : "Favorite",
                       systemImage: notebook.favorite ? "star.slash" : "star") {
                    Task {
                        try? await model.store.setNotebookFavorite(id: notebook.id, !notebook.favorite)
                        await reload()
                    }
                }
                Button("Tags…", systemImage: "tag") { showTags = true }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    confirmDelete = true
                }
            }
            .alert("Rename Notebook", isPresented: $showRename) {
                TextField("Title", text: $newTitle)
                Button("Rename") {
                    Task {
                        try? await model.store.renameNotebook(id: notebook.id, to: newTitle)
                        await reload()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Move \"\(notebook.title)\" to Trash?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Move to Trash", role: .destructive) {
                    Task {
                        try? await model.store.trashNotebook(id: notebook.id)
                        await reload()
                    }
                }
            }
            .sheet(isPresented: $showMove) {
                MoveSheet(itemName: notebook.title) { destination in
                    try? await model.store.moveNotebook(id: notebook.id, toFolder: destination)
                    await reload()
                }
            }
            .sheet(isPresented: $showTags) {
                TagEditorSheet(notebook: notebook) { await reload() }
            }
    }
}

struct FolderContextMenu: ViewModifier {
    @Environment(AppModel.self) private var model
    let folder: FolderInfo
    let reload: () async -> Void

    @State private var showRename = false
    @State private var newName = ""
    @State private var showMove = false
    @State private var confirmDelete = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("Rename", systemImage: "pencil") {
                    newName = folder.name
                    showRename = true
                }
                Button("Move…", systemImage: "folder") { showMove = true }
                Button(folder.favorite ? "Unfavorite" : "Favorite",
                       systemImage: folder.favorite ? "star.slash" : "star") {
                    Task {
                        try? await model.store.setFolderFavorite(path: folder.path, !folder.favorite)
                        await reload()
                        await model.refreshSidebar()
                    }
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    confirmDelete = true
                }
            }
            .alert("Rename Folder", isPresented: $showRename) {
                TextField("Name", text: $newName)
                Button("Rename") {
                    Task {
                        _ = try? await model.store.renameFolder(path: folder.path, to: newName)
                        await reload()
                        await model.refreshSidebar()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Move \"\(folder.name)\" and everything inside to Trash?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Move to Trash", role: .destructive) {
                    Task {
                        try? await model.store.trashFolder(path: folder.path)
                        await reload()
                        await model.refreshSidebar()
                    }
                }
            }
            .sheet(isPresented: $showMove) {
                MoveSheet(itemName: folder.name) { destination in
                    try? await model.store.moveFolder(path: folder.path, toFolder: destination)
                    await reload()
                    await model.refreshSidebar()
                }
            }
    }
}

extension View {
    func itemContextMenu(notebook: NotebookInfo, reload: @escaping () async -> Void) -> some View {
        modifier(NotebookContextMenu(notebook: notebook, reload: reload))
    }
    func itemContextMenu(folder: FolderInfo, reload: @escaping () async -> Void) -> some View {
        modifier(FolderContextMenu(folder: folder, reload: reload))
    }
}
```

- [ ] **Step 2: Implement `App/Library/MoveSheet.swift`**

```swift
import SwiftUI
import SketchLibrary

/// Flat folder picker: lists every folder (walked breadth-first) plus root.
struct MoveSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let itemName: String
    let onMove: (String) async -> Void

    @State private var allFolders: [FolderInfo] = []

    var body: some View {
        NavigationStack {
            List {
                Button {
                    Task { await onMove(""); dismiss() }
                } label: {
                    Label("Library (top level)", systemImage: "books.vertical")
                }
                ForEach(allFolders) { folder in
                    Button {
                        Task { await onMove(folder.path); dismiss() }
                    } label: {
                        Label(folder.path.replacingOccurrences(of: "/", with: " / "),
                              systemImage: "folder")
                    }
                }
            }
            .navigationTitle("Move \"\(itemName)\"")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                var result: [FolderInfo] = []
                var queue = (try? await model.store.folders(in: "")) ?? []
                while !queue.isEmpty {
                    let folder = queue.removeFirst()
                    result.append(folder)
                    queue.append(contentsOf: (try? await model.store.folders(in: folder.path)) ?? [])
                }
                allFolders = result.sorted { $0.path < $1.path }
            }
        }
    }
}
```

- [ ] **Step 3: Implement `App/Library/TagEditorSheet.swift`**

```swift
import SwiftUI
import SketchLibrary

struct TagEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let notebook: NotebookInfo
    let onDone: () async -> Void

    @State private var tags: [String] = []
    @State private var knownTags: [String] = []
    @State private var newTag = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Tags on \"\(notebook.title)\"") {
                    ForEach(tags, id: \.self) { tag in
                        Label(tag, systemImage: "tag.fill")
                    }
                    .onDelete { tags.remove(atOffsets: $0) }
                    HStack {
                        TextField("Add tag", text: $newTag)
                            .onSubmit(addTag)
                        Button("Add", action: addTag)
                            .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                let suggestions = knownTags.filter { !tags.contains($0) }
                if !suggestions.isEmpty {
                    Section("Existing tags") {
                        ForEach(suggestions, id: \.self) { tag in
                            Button { tags.append(tag) } label: {
                                Label(tag, systemImage: "plus")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Tags")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task {
                            try? await model.store.setTags(id: notebook.id, tags: tags)
                            await onDone()
                            await model.refreshSidebar()
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                tags = notebook.tags
                knownTags = (try? await model.store.allTags()) ?? []
            }
        }
    }

    func addTag() {
        let tag = newTag.trimmingCharacters(in: .whitespaces)
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        tags.append(tag)
        newTag = ""
    }
}
```

- [ ] **Step 4: Build**

Run: `xcodegen generate && xcodebuild -project SketchSketchSketch.xcodeproj -scheme SketchSketchSketch -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' build`
Expected: `BUILD SUCCEEDED`. (Remember: delete the inert `itemContextMenu` View extension stubs from `FolderContentView.swift` first.)

- [ ] **Step 5: Commit**

```bash
git add App
git commit -m "feat: context menus - rename, move, duplicate, favorite, tags, trash (P1-04..P1-08)"
```

---

### Task 16: Trash view

**Files:**
- Create: `App/Library/TrashView.swift` (delete the `TrashView` stub from `LibraryView.swift`)

- [ ] **Step 1: Implement `App/Library/TrashView.swift`**

```swift
import SwiftUI
import SketchLibrary

struct TrashView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [TrashItem] = []

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableView("Trash is empty", systemImage: "trash")
            }
            ForEach(items) { item in
                HStack {
                    Image(systemName: item.kind == .folder ? "folder" : "book.closed")
                    VStack(alignment: .leading) {
                        Text(item.displayName)
                        Text("Deleted \(item.trashedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Restore") {
                        Task {
                            try? await model.store.restore(trashID: item.id)
                            await reload()
                            await model.refreshSidebar()
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .swipeActions {
                    Button("Delete Now", role: .destructive) {
                        Task {
                            try? await model.store.deletePermanently(trashID: item.id)
                            await reload()
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .navigationTitle("Trash")
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Text("Items are deleted permanently after 30 days")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task { await reload() }
    }

    @MainActor
    func reload() async {
        items = (try? await model.store.trashItems()) ?? []
    }
}
```

- [ ] **Step 2: Build**

Run: `xcodegen generate && xcodebuild -project SketchSketchSketch.xcodeproj -scheme SketchSketchSketch -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' build`
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 3: Commit**

```bash
git add App
git commit -m "feat: trash view with restore and delete-now"
```

---

### Task 17: Page placeholder view (P1-14)

**Files:**
- Create: `App/PageView/PagePlaceholderView.swift` (delete the stub from `FolderContentView.swift`)

- [ ] **Step 1: Implement `App/PageView/PagePlaceholderView.swift`**

```swift
import SwiftUI
import PDFKit
import SketchLibrary
import SketchbookFormat

/// Read-only page view: renders the notebook's paper template (P1-14).
/// Phase 2 replaces this with the PencilKit canvas.
struct PagePlaceholderView: View {
    @Environment(AppModel.self) private var model
    let notebookID: UUID

    @State private var manifest: NotebookManifest?
    @State private var customImage: UIImage?
    @State private var loadError = false

    var body: some View {
        Group {
            if let manifest {
                ScrollView([.horizontal, .vertical]) {
                    PaperCanvasView(paper: manifest.paper, customImage: customImage)
                        .frame(width: manifest.paper.renderSize.width,
                               height: manifest.paper.renderSize.height)
                        .shadow(radius: 4)
                        .padding(40)
                }
                .navigationTitle(manifest.title)
                .navigationBarTitleDisplayMode(.inline)
            } else if loadError {
                ContentUnavailableView("Can't open this notebook",
                                       systemImage: "exclamationmark.triangle",
                                       description: Text("The notebook may be damaged or was created by a newer version of the app."))
            } else {
                ProgressView()
            }
        }
        .task { await load() }
    }

    @MainActor
    func load() async {
        do {
            let loaded = try await model.store.openNotebook(id: notebookID)
            manifest = loaded.manifest
            if loaded.manifest.paper.template == .custom,
               let ref = loaded.manifest.paper.customRef {
                let fileURL = loaded.packageURL.appendingPathComponent(ref)
                if fileURL.pathExtension.lowercased() == "pdf" {
                    if let doc = PDFDocument(url: fileURL), let page = doc.page(at: 0) {
                        customImage = page.thumbnail(of: loaded.manifest.paper.renderSize,
                                                     for: .mediaBox)
                    }
                } else {
                    customImage = UIImage(contentsOfFile: fileURL.path)
                }
            }
            try? await model.store.markOpened(id: notebookID)
        } catch {
            loadError = true
        }
    }
}
```

- [ ] **Step 2: Add `openNotebook` to the store**

Append to `Packages/SketchLibrary/Sources/SketchLibrary/LibraryStore+Search.swift`:
```swift
public struct OpenedNotebook: Sendable {
    public var manifest: NotebookManifest
    public var packageURL: URL
}

extension LibraryStore {
    /// Loads the manifest for display. Throws FormatError for damaged or
    /// newer-version packages — the UI maps that to "needs repair" (spec §6).
    public func openNotebook(id: UUID) throws -> OpenedNotebook {
        let record = try notebookRecord(id: id)
        let url = packageURL(id: id, folderPath: record.folderPath)
        return OpenedNotebook(manifest: try SketchbookPackage.open(at: url).manifest,
                              packageURL: url)
    }
}
```

Quick test (append inside `LibraryStoreTests`):
```swift
    func testOpenNotebookReturnsManifest() async throws {
        let nb = try await store.createNotebook(titled: "N", in: "",
                                                paper: Self.defaultPaper, cover: "red")
        let opened = try await store.openNotebook(id: nb.id)
        XCTAssertEqual(opened.manifest.id, nb.id)
    }
```

- [ ] **Step 3: Test and build**

Run: `cd Packages/SketchLibrary && swift test && cd ../.. && xcodegen generate && xcodebuild -project SketchSketchSketch.xcodeproj -scheme SketchSketchSketch -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' build`
Expected: tests pass, `BUILD SUCCEEDED`.

- [ ] **Step 4: Commit**

```bash
git add App Packages
git commit -m "feat: read-only page view rendering paper templates (P1-14)"
```

---

### Task 18: UI test — critical path (spec §7)

**Files:**
- Modify: `UITests/SketchUITests.swift`

- [ ] **Step 1: Write the UI test**

Replace `UITests/SketchUITests.swift`:
```swift
import XCTest

final class SketchUITests: XCTestCase {
    func testCriticalPath_createRenameFavoriteTagDeleteRestore() {
        let app = XCUIApplication()
        app.launch()

        // Create
        app.buttons["addMenu"].tap()
        app.buttons["New Notebook"].tap()
        let titleField = app.textFields["notebookTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("UITest Book")
        app.buttons["createNotebookButton"].tap()

        let cell = app.staticTexts["UITest Book"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5))

        // Rename via context menu
        cell.press(forDuration: 1.0)
        app.buttons["Rename"].tap()
        let renameField = app.textFields.firstMatch
        renameField.tap()
        renameField.typeText(" v2")
        app.buttons["Rename"].tap()
        XCTAssertTrue(app.staticTexts["UITest Book v2"].firstMatch.waitForExistence(timeout: 5))

        // Favorite
        app.staticTexts["UITest Book v2"].firstMatch.press(forDuration: 1.0)
        app.buttons["Favorite"].tap()

        // Delete to trash
        app.staticTexts["UITest Book v2"].firstMatch.press(forDuration: 1.0)
        app.buttons["Delete"].tap()
        app.buttons["Move to Trash"].tap()
        XCTAssertFalse(app.staticTexts["UITest Book v2"].firstMatch
            .waitForExistence(timeout: 2))

        // Restore from trash
        app.staticTexts["Trash"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["UITest Book v2"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Restore"].firstMatch.tap()
        app.staticTexts["All Notebooks"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["UITest Book v2"].firstMatch.waitForExistence(timeout: 5))
    }

    func testLaunchPerformance() {
        // X-02 proxy: cold launch metric. Budget asserted manually from the log.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
```

- [ ] **Step 2: Run UI tests**

Run: `xcodebuild -project SketchSketchSketch.xcodeproj -scheme SketchSketchSketch -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' test`
Expected: both tests pass. UI tests are timing-sensitive — if an element query fails, fix the query or add an accessibility identifier to the view rather than sleeping. Note the launch metric in the log; on simulator it should be well under 2 s (X-02 is formally measured on hardware later).

Note: the simulator persists Application Support between runs, so the critical-path test may find leftovers from earlier manual runs. If "UITest Book v2" already exists from a previous run, erase the simulator first: `xcrun simctl erase "iPad Pro 13-inch (M4)"`.

- [ ] **Step 3: Commit**

```bash
git add UITests
git commit -m "test: UI critical path - create/rename/favorite/trash/restore + launch metric"
```

---

### Task 19: Final verification sweep

**Files:** none new.

- [ ] **Step 1: Full test suite**

Run:
```bash
cd Packages/SketchbookFormat && swift test && cd ../..
cd Packages/SketchLibrary && swift test && cd ../..
xcodebuild -project SketchSketchSketch.xcodeproj -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' test
```
Expected: everything green.

- [ ] **Step 2: Manual smoke checklist (run the app in the simulator)**

Run: `xcrun simctl launch booted com.davidneto.sketchsketchsketch` after installing via `xcodebuild ... build` + `xcrun simctl install booted <path-to-.app>` (the .app path is under `DerivedData`; find it with `find ~/Library/Developer/Xcode/DerivedData -name 'SketchSketchSketch.app' -path '*iphonesimulator*' | head -1`).

Verify by hand, in both light and dark mode (X-06):
- Create nested folders 3 deep; create notebooks in each; sidebar tree discloses correctly.
- Each paper template (blank/ruled/grid/dotted) renders in the new-notebook preview and the page view; dark mode shows dark paper with visible lines.
- Drag a notebook onto a folder cell — it moves.
- Search finds notebooks by partial title and by tag; clears correctly.
- Favorites and Recents sidebar sections populate.
- Kill the app (swipe up) and relaunch — everything persists (X-10).

- [ ] **Step 3: Requirements check against the bible**

Confirm each of P1-01..P1-14 is implemented (this plan's task ↔ requirement map):
P1-01 Task 1 · P1-02 Tasks 2–4 · P1-03 Tasks 13–14 · P1-04 Tasks 6,7,9,15 ·
P1-05 Tasks 6,7,9,15 · P1-06 Tasks 8,15 · P1-07 Tasks 11,14 · P1-08 Tasks 8,15 ·
P1-09 Tasks 5,13,14 · P1-10 Tasks 12,14 · P1-11 Tasks 2,14 · P1-12 Tasks 14 ·
P1-13 Tasks 11,14 · P1-14 Task 17.

- [ ] **Step 4: Commit any fixes, then tag the phase**

```bash
git add -A
git commit -m "chore: phase 1 verification fixes" || true
git tag phase-1-complete
```
