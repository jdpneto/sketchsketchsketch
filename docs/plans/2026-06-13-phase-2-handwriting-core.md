# Phase 2 — Handwriting Core Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the read-only page placeholder with a real PencilKit writing experience — four named pens, both erasers, full-color tools, a virtualized continuously-scrolling page stack with page-scoped zoom, custom shape-snapping, deep undo, Apple Pencil gestures, per-page templates, and incremental autosave — implementing BIBLE.md P2-01..P2-13.

**Architecture:** A new pure `SketchCanvas` SPM package holds the algorithmic core (`ShapeFitter`, `ToolSettings`, colors) with host-run unit tests. `SketchbookFormat` gains pure per-page IO and page-editing helpers (`PageDrawingStore`, `NotebookPagesEditor`). The app target holds all PencilKit/UIKit glue: a `SketchbookDocument: UIDocument` with lazy per-page loading, a UIKit `PageCanvasView` (PKCanvasView + paper background), a virtualized `NotebookViewController` (live canvases for visible pages, raster previews off-screen, page-scoped zoom), a SwiftUI custom toolbar, and a notebook-level `UndoManager`. Filesystem stays the source of truth (Phase 1); the new document writes only dirty pages atomically.

**Tech Stack:** Swift 6 (strict concurrency `complete`), SwiftUI + UIKit interop, PencilKit, CoreGraphics, SwiftData (existing index), XcodeGen (`project.yml`), XCTest (host unit tests + app UI tests).

---

## Spec Notes (deviations and clarifications vs. the design spec)

The design spec is `docs/specs/2026-06-13-phase-2-handwriting-core-design.md`. This plan follows it with these implementation-level decisions, mirroring how the Phase 1 plan recorded its deviations:

1. **`UIDocument` lives in the app target, not `SketchbookFormat`.** The spec §1 lists `SketchbookDocument` under `SketchbookFormat`, but — exactly as the Phase 1 plan moved its `UIDocument` — UIKit isn't available to the macOS-host-testable packages. So the **pure** persistence logic (`PageDrawingStore`, `NotebookPagesEditor`) goes in `SketchbookFormat` (host-tested), and the thin `SketchbookDocument: UIDocument` shell goes in the **app target** (verified via UI tests). Same logic, testable boundary.
2. **`SketchCanvas` is pure** (Foundation + CoreGraphics only; no PencilKit/UIKit) so `ShapeFitter`/`ToolSettings` run under `swift test` on the host Mac. The app maps `PenStyle`/`EraserMode` to PencilKit tools and `RGBAColor` to `UIColor` at the glue layer.
3. **`SketchbookDocument` overrides the URL-level read/write** (`read(from:)`, `writeContents(_:to:for:originalContentsURL:)`) to manage the package directory directly — it does NOT use an in-memory `FileWrapper` snapshot, so a 200-page notebook never loads all pages (P2-13).
4. **There is no app-unit-test target** in `project.yml` (only `SketchUITests`). PencilKit/UIDocument tasks are verified by (a) the host-tested pure helpers they delegate to, (b) the `SketchUITests` critical-path test, and (c) manual run via the `run-sketchsketchsketch` skill. Pure-logic tasks use strict red-green TDD.
5. **Lasso selection is out of scope** (it is `P3-05`, Phase 3). The toolbar leaves visual room for it but no lasso code or model field is added.
6. **Arrow detection is conservative** (P2-10): if the arrow heuristic is uncertain it falls back to a plain `line`, never a wrong snap.

## Conventions used throughout

- **New/changed `project.yml` ⇒ regenerate the project:** run `xcodegen generate` before building in Xcode/`xcodebuild`. (XcodeGen is the source of truth; `*.xcodeproj` is gitignored.)
- **Run package unit tests from the package directory:** `cd Packages/SketchCanvas && swift test` (likewise `SketchbookFormat`). They run on the host Mac — fast, no simulator.
- **Build the app / run UI tests** via `xcodebuild` against an iPad simulator, or use the **`run-sketchsketchsketch`** skill (it is the verified build/run/test driver for this repo — prefer it for app build, simulator run, screenshots, and the UI test bundle).
- **Swift 6 strict concurrency:** types crossing actor/Sendable boundaries must be `Sendable`. Match the existing code (e.g. `NotebookManifest`, `PaperSpec` are `Sendable`).
- **`XCTAssert*` take non-async autoclosures** — never `await` inside them. Bind first: `let x = try await foo(); XCTAssertEqual(x, y)`. (Phase 1 convention.)
- **Commit after every green test run** (`feat:`/`test:`/`refactor:` prefixes as in Phase 1 history). Never commit red.
- **`@MainActor`** for all UIKit/PencilKit view code; the document and stores are reached via async calls, as Phase 1's UI does.
- **Page geometry** comes from `SketchbookFormat.PaperGeometry` and `PaperSpec.renderSize` — never hardcode page sizes.

---

## Shared Interface Contract

**This is the single source of truth for every type signature, name, and file path in this plan.** Every task below uses these exact names. Do not rename or re-shape them; if a task needs a new symbol, it is defined in that task.

### Package `SketchCanvas` (pure: `import Foundation` / `import CoreGraphics`)

Files under `Packages/SketchCanvas/Sources/SketchCanvas/`:

```swift
// RGBAColor.swift
public struct RGBAColor: Codable, Equatable, Sendable {
    public var red: Double, green: Double, blue: Double, alpha: Double   // each 0...1
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1)
    public static let black: RGBAColor          // (0,0,0,1)
    public func withAlpha(_ a: Double) -> RGBAColor
}

// PenStyle.swift
public enum PenStyle: String, Codable, CaseIterable, Sendable {
    case fountain, ballpoint, pencil, highlighter
    public var defaultWidth: Double { get }     // points: fountain 3, ballpoint 2, pencil 3, highlighter 18
    public var defaultColor: RGBAColor { get }   // pens black; highlighter yellow @ alpha 0.3
    public var defaultsToTranslucent: Bool { get } // true only for .highlighter
}

// EraserMode.swift
public enum EraserMode: String, Codable, CaseIterable, Sendable { case stroke, pixel }

// ToolSelection.swift
public enum ToolSelection: Codable, Equatable, Sendable { case pen(PenStyle), eraser }

// ToolSettings.swift
public struct ToolSettings: Codable, Equatable, Sendable {
    public struct PenConfig: Codable, Equatable, Sendable {
        public var color: RGBAColor
        public var width: Double
        public init(color: RGBAColor, width: Double)
    }
    public var fountain: PenConfig
    public var ballpoint: PenConfig
    public var pencil: PenConfig
    public var highlighter: PenConfig
    public var eraserMode: EraserMode
    public var eraserWidth: Double
    public var selected: ToolSelection
    public init(fountain: PenConfig, ballpoint: PenConfig, pencil: PenConfig,
                highlighter: PenConfig, eraserMode: EraserMode, eraserWidth: Double,
                selected: ToolSelection)
    public static var defaults: ToolSettings { get }            // each pen from its PenStyle defaults; eraser .stroke width 20; selected .pen(.fountain)
    public func config(for style: PenStyle) -> PenConfig
    public mutating func setConfig(_ config: PenConfig, for style: PenStyle)
}

// ToolSettingsStore.swift
public enum ToolSettingsStore {
    public static func load(from url: URL) -> ToolSettings      // returns .defaults if missing/corrupt
    public static func save(_ settings: ToolSettings, to url: URL) throws   // atomic, pretty JSON
}

// Geometry.swift  (internal helpers for ShapeFitter; `internal`, tested via @testable)
enum StrokeGeometry {
    static func pathLength(_ pts: [CGPoint]) -> CGFloat
    static func resampled(_ pts: [CGPoint], count: Int) -> [CGPoint]      // even arc-length samples
    static func boundingBox(_ pts: [CGPoint]) -> CGRect
    static func isClosed(_ pts: [CGPoint], toleranceFraction: CGFloat) -> Bool  // endpoint gap < tol * pathLength
    static func dominantCorners(_ pts: [CGPoint], maxCorners: Int) -> [CGPoint] // high-curvature vertices
    static func perpendicularDistance(_ p: CGPoint, toLineFrom a: CGPoint, to b: CGPoint) -> CGFloat
}

// FittedShape.swift
public enum FittedShape: Equatable, Sendable {
    case line(from: CGPoint, to: CGPoint)
    case arrow(from: CGPoint, to: CGPoint)            // shaft start -> head tip
    case rectangle(CGRect)
    case ellipse(in: CGRect)
    case triangle([CGPoint])                          // exactly 3 vertices
    /// Points to re-stroke an idealized version. Closed shapes repeat the first point at the end.
    public func idealizedPoints() -> [CGPoint]
}

// ShapeFitter.swift
public struct ShapeFitter {
    public struct Options: Sendable {
        public var closedToleranceFraction: CGFloat   // default 0.18
        public var lineResidualTolerance: CGFloat     // max avg perp distance for a line, default 6
        public var shapeResidualTolerance: CGFloat    // max avg fit error for rect/ellipse/triangle, default 0.12 of diagonal
        public var minPathLength: CGFloat             // ignore tiny strokes, default 40
        public static let `default`: Options
    }
    public init(options: Options = .default)
    /// Best-fit shape above threshold, or nil if the stroke should stay freehand.
    public func fit(points: [CGPoint]) -> FittedShape?
}
```

`Packages/SketchCanvas/Package.swift` mirrors `SketchbookFormat/Package.swift` (tools 6.0, platforms iOS 18 + macOS 15, `.target(name:"SketchCanvas")` + `.testTarget(name:"SketchCanvasTests", dependencies:["SketchCanvas"])`).

### Package `SketchbookFormat` additions (pure: `import Foundation`)

Files under `Packages/SketchbookFormat/Sources/SketchbookFormat/`:

```swift
// PageDrawingStore.swift
public struct PageDrawingStore: Sendable {
    public let packageURL: URL
    public init(packageURL: URL)
    public func drawingData(for pageID: UUID) throws -> Data        // Data() if file is empty; throws if unreadable & present
    public func writeDrawingData(_ data: Data, for pageID: UUID) throws   // atomic write into pages/<id>.drawing
    public func createEmptyPageFile(for pageID: UUID) throws         // writes empty Data (matches SketchbookPackage.create)
    public func deletePageFile(for pageID: UUID) throws              // no-op if absent
    // uses the existing SketchbookPackage(url:manifest:).pageFileURL(for:) path convention
}

// NotebookPagesEditor.swift
public enum NotebookPagesEditor {
    /// Inserts a page entry at `index` (nil = append) and creates its empty drawing file. Returns the new page id.
    @discardableResult
    public static func addPage(to manifest: inout NotebookManifest, at index: Int?,
                               paperOverride: PaperSpec?, store: PageDrawingStore,
                               id: UUID = UUID()) throws -> UUID
    /// Removes the page entry and its drawing file. Throws PagesError.lastPage if it is the only page.
    public static func deletePage(from manifest: inout NotebookManifest, id: UUID,
                                  store: PageDrawingStore) throws
    /// Reorders the page entry array (no file IO). Clamps invalid indices by throwing PagesError.badIndex.
    public static func movePage(in manifest: inout NotebookManifest, from: Int, to: Int) throws
}
public enum PagesError: Error, Equatable { case lastPage, badIndex, pageNotFound }
```

Page IDs and the `pages/<uuid>.drawing` layout already exist (`NotebookManifest.PageEntry`, `SketchbookPackage.pageFileURL(for:)`). The manifest is persisted by the caller (`SketchbookDocument`), not by the editor.

### App target (PencilKit + UIKit; all `@MainActor`)

Files under `App/PageView/` (new) unless noted:

```swift
// SketchbookDocument.swift   — UIDocument subclass (app target)
@MainActor final class SketchbookDocument: UIDocument {
    private(set) var manifest: NotebookManifest
    private var store: PageDrawingStore
    init(fileURL: URL, manifest: NotebookManifest)         // manifest comes from LibraryStore.openNotebook
    // Lazy, cached per-page drawing access:
    func drawingData(for pageID: UUID) -> Data            // reads on demand, caches in memory
    func setDrawingData(_ data: Data, for pageID: UUID)    // updates cache, marks page dirty, updateChangeCount(.done)
    // Page ops (delegate to NotebookPagesEditor, then mark document changed):
    @discardableResult func addPage(at index: Int?, paperOverride: PaperSpec?) -> UUID
    func deletePage(id: UUID); func movePage(from: Int, to: Int)
    func paperSpec(forPageAt index: Int) -> PaperSpec       // pageOverride ?? manifest.paper
    func setPaperOverride(_ spec: PaperSpec?, forPageAt index: Int)
    // Overridden: read(from:), contents(forType:)/writeContents(...) to write only dirty pages + manifest atomically.
}

// PaperBackgroundView.swift  — UIKit paper renderer (mirrors PaperCanvasView via PaperGeometry)
@MainActor final class PaperBackgroundView: UIView {
    var paper: PaperSpec { didSet { setNeedsDisplay() } }
    var customImage: UIImage?
    init(paper: PaperSpec)
    convenience init()                                     // pooled default (blank A4 portrait)
    override func draw(_ rect: CGRect)                      // dark-mode aware (traitCollection.userInterfaceStyle)
}

// PageCanvasView.swift  — one editable page (PKCanvasView + paper background)
@MainActor final class PageCanvasView: UIView {
    let canvas: PKCanvasView
    init(paper: PaperSpec)
    convenience init()                                     // pooled default (blank A4 portrait)
    var onDrawingChanged: ((Data) -> Void)?                // fires on every change; debounced by the autosave coordinator (Task 30)
    func updatePaper(_ paper: PaperSpec, customImage: UIImage?) // re-skins the page template in place
    func publishInkAccessibility()                         // accessibilityValue = "empty"/"hasInk"
    var onStrokeEnded: (() -> Void)?                       // for shape-snap hold detection
    func configure(paper: PaperSpec, customImage: UIImage?, drawingData: Data)
    func apply(tool: PKTool)
    func setDrawingPolicy(_ policy: PKCanvasViewDrawingPolicy)
    func setSharedUndoManager(_ manager: UndoManager)      // canvas uses this manager (override undoManager)
}

// ToolApplier.swift  — maps SketchCanvas model -> PencilKit tools
enum ToolApplier {
    static func pkTool(for settings: ToolSettings) -> PKTool   // .pen(style)->PKInkingTool(inkType,uiColor,width); .eraser->PKEraserTool(mode,width)
    static func inkType(for style: PenStyle) -> PKInkingTool.InkType  // fountain->.fountainPen, ballpoint->.pen, pencil->.pencil, highlighter->.marker
}
extension UIColor { convenience init(_ c: RGBAColor) }      // glue
extension RGBAColor { init(_ color: UIColor) }

// ToolController.swift  — ObservableObject holding ToolSettings, persists app-globally
@MainActor final class ToolController: ObservableObject {
    @Published private(set) var settings: ToolSettings
    init(settingsURL: URL)                                  // loads via ToolSettingsStore
    func select(_ selection: ToolSelection)
    func updatePen(_ style: PenStyle, color: RGBAColor?, width: Double?)
    func updateEraser(mode: EraserMode?, width: Double?)
    var currentTool: PKTool { ToolApplier.pkTool(for: settings) }   // recomputed on change
    // every mutation persists via ToolSettingsStore.save (debounced) and republishes
}

// ToolbarView.swift  — SwiftUI custom toolbar (P2-02, P2-03, P2-04, P2-09 buttons)
struct ToolbarView: View {                                 // binds to ToolController + undo/redo closures + pencilOnly toggle
    @ObservedObject var tools: ToolController
    let canUndo: Bool, canRedo: Bool
    let onUndo: () -> Void, onRedo: () -> Void
    @Binding var pencilOnly: Bool
    @Binding var showColorPalette: Bool                    // when true, opens the selected pen's color/settings popover
}

// PageCell.swift  — UICollectionViewCell: live PageCanvasView OR raster preview
@MainActor final class PageCell: UICollectionViewCell {
    private(set) var liveView: PageCanvasView?
    private(set) var livePageID: UUID?
    var onFlush: ((UUID, Data) -> Void)?                   // (pageID, drawing bytes) when a dirty live page is recycled
    func showLive(_ view: PageCanvasView, pageID: UUID)
    func showPreview(_ image: UIImage?, paper: PaperSpec, customImage: UIImage?)
    func updatePaper(_ paper: PaperSpec, customImage: UIImage?) // forwards to liveView or preview
    func flushIfDirty()                                     // saves the live page before recycling
}

// PagePreviewCache.swift — in-memory LRU of UIImage previews keyed by pageID
@MainActor final class PagePreviewCache {
    func preview(for pageID: UUID) -> UIImage?
    func setPreview(_ image: UIImage, for pageID: UUID)
    func invalidate(_ pageID: UUID)
    func removeAll()
}

// NotebookViewController.swift — virtualized vertical collection (the heart of P2-07/08/13)
@MainActor final class NotebookViewController: UIViewController {
    init(document: SketchbookDocument, tools: ToolController)
    // builds UICollectionView (vertical, one page per row), lazy drawing load for visible cells,
    // raster previews off-screen, page-scoped zoom coordination, infinite-next-page, autosave wiring,
    // hosts a notebook-level UndoManager (override var undoManager), thumbnail navigator, page indicator.
    var visiblePageIndex: Int { get }
    var onUndoStateChanged: ((Bool, Bool) -> Void)?         // (canUndo, canRedo)
    var onShowColorPalette: (() -> Void)?
    func performUndo()                                      // notebookUndoManager.undo() then refreshUndoToolbarState()
    func performRedo()
    func refreshUndoToolbarState()                          // onUndoStateChanged?(canUndo, canRedo)
    func setPencilOnly(_ on: Bool)                          // flips drawingPolicy on every live PageCanvasView
    func addPageAtEnd()
    func visibleCell(forPageAt index: Int) -> PageCell?
    func customImage(for spec: PaperSpec) -> UIImage?
    func applyCurrentToolToVisibleCanvases()
}

// NotebookView.swift — SwiftUI View composing the page screen (replaces PagePlaceholderView)
struct NotebookView: View {
    let notebookID: UUID
    // loads via AppModel.store.openNotebook + markOpened, builds SketchbookDocument + NotebookViewController,
    // then hosts it (NotebookHostView) with the ToolbarView inset + an Add-Page toolbar item.
}
// NotebookHostView.swift — UIViewControllerRepresentable wrapping the built NotebookViewController
struct NotebookHostView: UIViewControllerRepresentable {
    let controller: NotebookViewController
}

// ShapeSnapController.swift — hold-to-snap (P2-10)
@MainActor final class ShapeSnapController {
    init(fitter: ShapeFitter = ShapeFitter())
    // observes stroke-end + a hold timer; on hold, runs fitter on the last stroke's points and,
    // if a shape is returned, replaces that PKStroke with an idealized stroke registered for undo.
    func handleStrokeEnded(on canvas: PKCanvasView, undoManager: UndoManager)
}

// PencilInteractionController.swift — P2-06
@MainActor final class PencilInteractionController: NSObject, UIPencilInteractionDelegate {
    var onDoubleTap: (UIPencilPreferredAction) -> Void      // resolves UIPencilInteraction.preferredTapAction
    var onSqueeze: (UIPencilPreferredAction) -> Void        // preferredSqueezeAction (iOS 17.5+, guarded)
}
```

`AppModel.store.openNotebook(id:)` returns a value with `.manifest: NotebookManifest` and `.packageURL: URL` (existing, used by the current `PagePlaceholderView`); `markOpened(id:)` exists. `NotebookView` replaces `PagePlaceholderView` at `App/Library/FolderContentView.swift:57`.

### App-global tool settings location

`ToolController` and `NotebookView` read the settings URL from `AppModel`: add a computed `var toolSettingsURL: URL` on `AppModel` = `Application Support/SketchSketchSketch/tools.json` (the same `root` `AppModel.init` already computes).

---

## Task Index

Pure-logic tasks (✅ host TDD) vs. glue tasks (🔧 build + UI-test / `run-sketchsketchsketch` verification).

| # | Task | Files | Verify |
|---|------|-------|--------|
| 1 | Scaffold `SketchCanvas` package, wire into `project.yml` + app deps | `Packages/SketchCanvas/*`, `project.yml` | 🔧 |
| 2 | `RGBAColor` | `SketchCanvas/RGBAColor.swift` | ✅ |
| 3 | `PenStyle` (+ defaults) | `SketchCanvas/PenStyle.swift` | ✅ |
| 4 | `EraserMode`, `ToolSelection` | `SketchCanvas/EraserMode.swift`, `ToolSelection.swift` | ✅ |
| 5 | `ToolSettings` + `ToolSettingsStore` | `SketchCanvas/ToolSettings.swift`, `ToolSettingsStore.swift` | ✅ |
| 6 | `FittedShape` + `idealizedPoints()` | `SketchCanvas/FittedShape.swift` | ✅ |
| 7 | `StrokeGeometry` helpers | `SketchCanvas/Geometry.swift` | ✅ |
| 8 | `ShapeFitter` line fit | `SketchCanvas/ShapeFitter.swift` | ✅ |
| 9 | `ShapeFitter` rectangle fit | `SketchCanvas/ShapeFitter.swift` | ✅ |
| 10 | `ShapeFitter` ellipse fit | `SketchCanvas/ShapeFitter.swift` | ✅ |
| 11 | `ShapeFitter` triangle fit | `SketchCanvas/ShapeFitter.swift` | ✅ |
| 12 | `ShapeFitter` arrow + top-level `fit()` classification | `SketchCanvas/ShapeFitter.swift` | ✅ |
| 13 | `PageDrawingStore` | `SketchbookFormat/PageDrawingStore.swift` | ✅ |
| 14 | `NotebookPagesEditor` (+ `PagesError`) | `SketchbookFormat/NotebookPagesEditor.swift` | ✅ |
| 15 | `SketchbookDocument` (UIDocument, lazy, dirty, autosave) | `App/PageView/SketchbookDocument.swift` | 🔧 |
| 16 | `PaperBackgroundView` (UIKit paper) | `App/PageView/PaperBackgroundView.swift` | 🔧 |
| 17 | `PageCanvasView` (PKCanvasView + paper) | `App/PageView/PageCanvasView.swift` | 🔧 |
| 18 | `ToolApplier` + `UIColor`/`RGBAColor` glue | `App/PageView/ToolApplier.swift` | 🔧 |
| 19 | `ToolController` + app-global persistence | `App/PageView/ToolController.swift`, `App/AppModel.swift` | 🔧 |
| 20 | `ToolbarView` (pens/eraser/color/width/undo) | `App/PageView/ToolbarView.swift` | 🔧 |
| 21 | `PagePreviewCache` + `PageCell` | `App/PageView/PagePreviewCache.swift`, `PageCell.swift` | 🔧 |
| 22 | `NotebookViewController` virtualized collection + lazy load | `App/PageView/NotebookViewController.swift` | 🔧 |
| 23 | Page-scoped zoom + outer-scroll gesture coordination | `App/PageView/NotebookViewController.swift` | 🔧 |
| 24 | Thumbnail navigator, page indicator, add/insert/delete + infinite-next-page | `App/PageView/NotebookViewController.swift` | 🔧 |
| 25 | Notebook-level `UndoManager` wiring (gestures/shortcuts/buttons) | `App/PageView/NotebookViewController.swift`, `PageCanvasView.swift` | 🔧 |
| 26 | `ShapeSnapController` hold-to-snap integration | `App/PageView/ShapeSnapController.swift` | 🔧 |
| 27 | `PencilInteractionController` (double-tap, squeeze, barrel-roll) | `App/PageView/PencilInteractionController.swift` | 🔧 |
| 28 | Per-page template override UI + pencil-only toggle + dark-mode ink preservation | `App/PageView/*` | 🔧 |
| 29 | `NotebookView` replaces `PagePlaceholderView`; wire `markOpened` | `App/PageView/NotebookView.swift`, `App/Library/FolderContentView.swift` | 🔧 |
| 30 | Autosave end-to-end + Scribble verification | `App/PageView/*` | 🔧 |
| 31 | Performance: 200-page lazy-open budget (P2-13) | `SketchbookFormat` test + UI metric | ✅/🔧 |
| 32 | UI critical-path test | `UITests/SketchUITests.swift` | 🔧 |

---

## Detailed Tasks

### Task 1: Scaffold `SketchCanvas` package, wire into `project.yml` + app deps

The pure algorithmic core of Phase 2 lives in a new local SPM package so it runs
under `swift test` on the host Mac, exactly like `SketchbookFormat`. This task
creates the package with an initial source file and a smoke test, registers it in
`project.yml` (both under `packages:` and as an app-target dependency), regenerates
the project, and proves the package's tests run green.

**Files:**
- Create: `Packages/SketchCanvas/Package.swift`
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/SketchCanvas.swift`
- Create: `Packages/SketchCanvas/Tests/SketchCanvasTests/SketchCanvasVersionTests.swift`
- Modify: `project.yml:6-10` (add `SketchCanvas` under `packages:`)
- Modify: `project.yml:16-18` (add the app-target dependency)

- [ ] **Step 1: Package manifest**

`Packages/SketchCanvas/Package.swift` (mirrors `SketchbookFormat/Package.swift`):
```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SketchCanvas",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "SketchCanvas", targets: ["SketchCanvas"])],
    targets: [
        .target(name: "SketchCanvas"),
        .testTarget(name: "SketchCanvasTests", dependencies: ["SketchCanvas"]),
    ]
)
```

- [ ] **Step 2: Write the initial source file**

`Packages/SketchCanvas/Sources/SketchCanvas/SketchCanvas.swift`:
```swift
import Foundation

/// Pure (Foundation + CoreGraphics) algorithmic core for the Phase 2 canvas:
/// tool model, color model, and the custom shape fitter. No PencilKit/UIKit so
/// it runs under `swift test` on the host Mac.
public enum SketchCanvas {
    /// Bumped when the on-disk `tools.json` shape changes. Phase 2 ships `1`.
    public static let toolSettingsVersion = 1
}
```

- [ ] **Step 3: Write the failing test**

`Packages/SketchCanvas/Tests/SketchCanvasTests/SketchCanvasVersionTests.swift`:
```swift
import XCTest
@testable import SketchCanvas

final class SketchCanvasVersionTests: XCTestCase {
    func testToolSettingsVersionIsOne() {
        XCTAssertEqual(SketchCanvas.toolSettingsVersion, 1)
    }
}
```

- [ ] **Step 4: Run it, expect FAIL**

The package builds and the test passes immediately (this is the scaffold smoke
test), but run it now to confirm the new package compiles and the harness sees it:

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'All tests' passed`, 1 test. (If `swift test` cannot find the
package, the directory layout under `Sources/SketchCanvas` / `Tests/SketchCanvasTests`
is wrong — fix the paths, not the manifest.)

- [ ] **Step 5: Wire the package into `project.yml` under `packages:`**

Modify `project.yml` — add the `SketchCanvas` entry so the existing `packages:`
block (`project.yml:6-10`) becomes:
```yaml
packages:
  SketchbookFormat:
    path: Packages/SketchbookFormat
  SketchLibrary:
    path: Packages/SketchLibrary
  SketchCanvas:
    path: Packages/SketchCanvas
```

- [ ] **Step 6: Add the app-target dependency**

Modify `project.yml` — add the dependency so the app target's `dependencies:` block
(`project.yml:16-18`) becomes:
```yaml
    dependencies:
      - package: SketchbookFormat
      - package: SketchLibrary
      - package: SketchCanvas
```

- [ ] **Step 7: Regenerate the project and build the app**

Run:
```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
Expected: `Created project at .../SketchSketchSketch.xcodeproj`.

Then build (prefer the `run-sketchsketchsketch` skill; fallback shown):
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build
```
Expected: `BUILD SUCCEEDED`. (The app target now links `SketchCanvas`; nothing
imports it yet, so the build only proves the dependency graph resolves.)

- [ ] **Step 8: Commit**

```bash
git add Packages/SketchCanvas project.yml
git commit -m "feat: scaffold pure SketchCanvas SPM package, wire into project (P2-02)"
```

---

### Task 2: `RGBAColor`

A `Codable`/`Sendable` color value the tool model stores per pen. The app maps it
to `UIColor` at the glue layer (Task 18); here it is pure data with a `black`
constant and an alpha helper used by the highlighter defaults.

**Files:**
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/RGBAColor.swift`
- Test: `Packages/SketchCanvas/Tests/SketchCanvasTests/RGBAColorTests.swift`

- [ ] **Step 1: Write the failing test**

`Packages/SketchCanvas/Tests/SketchCanvasTests/RGBAColorTests.swift`:
```swift
import XCTest
@testable import SketchCanvas

final class RGBAColorTests: XCTestCase {
    func testInitDefaultsAlphaToOne() {
        let c = RGBAColor(red: 0.2, green: 0.4, blue: 0.6)
        XCTAssertEqual(c.red, 0.2)
        XCTAssertEqual(c.green, 0.4)
        XCTAssertEqual(c.blue, 0.6)
        XCTAssertEqual(c.alpha, 1)
    }

    func testBlackConstant() {
        XCTAssertEqual(RGBAColor.black, RGBAColor(red: 0, green: 0, blue: 0, alpha: 1))
    }

    func testWithAlphaKeepsChannelsReplacesAlpha() {
        let yellow = RGBAColor(red: 1, green: 1, blue: 0, alpha: 1)
        let faded = yellow.withAlpha(0.3)
        XCTAssertEqual(faded, RGBAColor(red: 1, green: 1, blue: 0, alpha: 0.3))
        // Original is untouched (value semantics).
        XCTAssertEqual(yellow.alpha, 1)
    }

    func testCodableRoundTrip() throws {
        let c = RGBAColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.4)
        let data = try JSONEncoder().encode(c)
        let decoded = try JSONDecoder().decode(RGBAColor.self, from: data)
        XCTAssertEqual(decoded, c)
    }
}
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `cannot find 'RGBAColor' in scope`.

- [ ] **Step 3: Implement `RGBAColor.swift`**

```swift
import Foundation

/// An sRGB color with straight (non-premultiplied) alpha, each channel `0...1`.
/// Pure data; the app maps it to/from `UIColor` at the glue layer.
public struct RGBAColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let black = RGBAColor(red: 0, green: 0, blue: 0, alpha: 1)

    /// Returns a copy with the same channels and the given alpha.
    public func withAlpha(_ a: Double) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: a)
    }
}
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'All tests' passed`, 5 tests (1 scaffold + 4 new).

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: RGBAColor codable color value with black + withAlpha (P2-03)"
```

---

### Task 3: `PenStyle` (+ defaults)

The four named pens (P2-02). Each style exposes its default width, default color,
and whether it defaults to translucent ink (only the highlighter does). These
defaults seed `ToolSettings.defaults` in Task 5 and drive the `.marker` translucent
mapping at the glue layer (Task 18).

**Files:**
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/PenStyle.swift`
- Test: `Packages/SketchCanvas/Tests/SketchCanvasTests/PenStyleTests.swift`

- [ ] **Step 1: Write the failing test**

`Packages/SketchCanvas/Tests/SketchCanvasTests/PenStyleTests.swift`:
```swift
import XCTest
@testable import SketchCanvas

final class PenStyleTests: XCTestCase {
    func testAllCasesAndRawValues() {
        XCTAssertEqual(PenStyle.allCases, [.fountain, .ballpoint, .pencil, .highlighter])
        XCTAssertEqual(PenStyle.fountain.rawValue, "fountain")
        XCTAssertEqual(PenStyle.highlighter.rawValue, "highlighter")
    }

    func testDefaultWidths() {
        XCTAssertEqual(PenStyle.fountain.defaultWidth, 3)
        XCTAssertEqual(PenStyle.ballpoint.defaultWidth, 2)
        XCTAssertEqual(PenStyle.pencil.defaultWidth, 3)
        XCTAssertEqual(PenStyle.highlighter.defaultWidth, 18)
    }

    func testPensDefaultToBlack() {
        XCTAssertEqual(PenStyle.fountain.defaultColor, .black)
        XCTAssertEqual(PenStyle.ballpoint.defaultColor, .black)
        XCTAssertEqual(PenStyle.pencil.defaultColor, .black)
    }

    func testHighlighterDefaultsToTranslucentYellow() {
        let c = PenStyle.highlighter.defaultColor
        XCTAssertEqual(c, RGBAColor(red: 1, green: 0.9, blue: 0, alpha: 0.3))
    }

    func testDefaultsToTranslucentOnlyForHighlighter() {
        XCTAssertFalse(PenStyle.fountain.defaultsToTranslucent)
        XCTAssertFalse(PenStyle.ballpoint.defaultsToTranslucent)
        XCTAssertFalse(PenStyle.pencil.defaultsToTranslucent)
        XCTAssertTrue(PenStyle.highlighter.defaultsToTranslucent)
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(PenStyle.ballpoint)
        XCTAssertEqual(try JSONDecoder().decode(PenStyle.self, from: data), .ballpoint)
    }
}
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `cannot find 'PenStyle' in scope`.

- [ ] **Step 3: Implement `PenStyle.swift`**

```swift
import Foundation

/// The four named pens (P2-02). Each maps to a native PencilKit ink type at the
/// glue layer (Task 18: fountain → .fountainPen, ballpoint → .pen,
/// pencil → .pencil, highlighter → .marker).
public enum PenStyle: String, Codable, CaseIterable, Sendable {
    case fountain, ballpoint, pencil, highlighter

    /// Default stroke width in points.
    public var defaultWidth: Double {
        switch self {
        case .fountain: 3
        case .ballpoint: 2
        case .pencil: 3
        case .highlighter: 18
        }
    }

    /// Default ink color. Pens are opaque black; the highlighter is translucent yellow.
    public var defaultColor: RGBAColor {
        switch self {
        case .fountain, .ballpoint, .pencil: .black
        case .highlighter: RGBAColor(red: 1, green: 0.9, blue: 0, alpha: 0.3)
        }
    }

    /// Whether this style defaults to translucent ink (true only for the highlighter).
    public var defaultsToTranslucent: Bool {
        self == .highlighter
    }
}
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'All tests' passed`, 11 tests (5 prior + 6 new).

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: PenStyle with per-pen default width/color/translucency (P2-02)"
```

---

### Task 4: `EraserMode` + `ToolSelection`

`EraserMode` distinguishes whole-stroke from pixel erasing (P2-04); `ToolSelection`
records the currently-active tool (a pen of a given style, or the eraser) so the
last-used tool persists and survives an eraser detour (spec §5). Both are `Codable`
so they round-trip inside `ToolSettings` (Task 5).

**Files:**
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/EraserMode.swift`
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/ToolSelection.swift`
- Test: `Packages/SketchCanvas/Tests/SketchCanvasTests/ToolSelectionTests.swift`

- [ ] **Step 1: Write the failing test**

`Packages/SketchCanvas/Tests/SketchCanvasTests/ToolSelectionTests.swift`:
```swift
import XCTest
@testable import SketchCanvas

final class ToolSelectionTests: XCTestCase {
    func testEraserModeCasesAndRawValues() {
        XCTAssertEqual(EraserMode.allCases, [.stroke, .pixel])
        XCTAssertEqual(EraserMode.stroke.rawValue, "stroke")
        XCTAssertEqual(EraserMode.pixel.rawValue, "pixel")
    }

    func testEraserModeCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(EraserMode.pixel)
        XCTAssertEqual(try JSONDecoder().decode(EraserMode.self, from: data), .pixel)
    }

    func testToolSelectionEquality() {
        XCTAssertEqual(ToolSelection.pen(.fountain), ToolSelection.pen(.fountain))
        XCTAssertNotEqual(ToolSelection.pen(.fountain), ToolSelection.pen(.ballpoint))
        XCTAssertNotEqual(ToolSelection.pen(.fountain), ToolSelection.eraser)
        XCTAssertEqual(ToolSelection.eraser, ToolSelection.eraser)
    }

    func testToolSelectionPenCodableRoundTrip() throws {
        let sel = ToolSelection.pen(.highlighter)
        let decoded = try JSONDecoder().decode(ToolSelection.self,
                                               from: try JSONEncoder().encode(sel))
        XCTAssertEqual(decoded, sel)
    }

    func testToolSelectionEraserCodableRoundTrip() throws {
        let sel = ToolSelection.eraser
        let decoded = try JSONDecoder().decode(ToolSelection.self,
                                               from: try JSONEncoder().encode(sel))
        XCTAssertEqual(decoded, sel)
    }
}
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `cannot find 'EraserMode' in scope`.

- [ ] **Step 3: Implement `EraserMode.swift` and `ToolSelection.swift`**

`Packages/SketchCanvas/Sources/SketchCanvas/EraserMode.swift`:
```swift
import Foundation

/// Whole-stroke vs. pixel erasing (P2-04). Maps to PKEraserTool's
/// `.vector` / `.bitmap` at the glue layer (Task 18).
public enum EraserMode: String, Codable, CaseIterable, Sendable {
    case stroke, pixel
}
```

`Packages/SketchCanvas/Sources/SketchCanvas/ToolSelection.swift`:
```swift
import Foundation

/// The currently-active tool: a pen of a given style, or the eraser.
/// Persisted inside `ToolSettings` so the last-used tool survives across launches
/// and an eraser detour (spec §5).
public enum ToolSelection: Codable, Equatable, Sendable {
    case pen(PenStyle)
    case eraser
}
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'All tests' passed`, 16 tests (11 prior + 5 new).

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: EraserMode + ToolSelection codable tool-state enums (P2-04)"
```

---

### Task 5: `ToolSettings` + `ToolSettingsStore`

The app-global tool model (spec §4): explicit per-pen `PenConfig` fields (kept flat,
not a dictionary, for clean `Codable` JSON), the eraser mode/width, and the
last-selected tool. `ToolSettingsStore` loads it from a URL — returning `.defaults`
when the file is missing or corrupt — and saves it atomically as pretty JSON. This
is what the app persists to `Application Support/.../tools.json` (Task 19).

**Files:**
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/ToolSettings.swift`
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/ToolSettingsStore.swift`
- Test: `Packages/SketchCanvas/Tests/SketchCanvasTests/ToolSettingsTests.swift`

- [ ] **Step 1: Write the failing test**

`Packages/SketchCanvas/Tests/SketchCanvasTests/ToolSettingsTests.swift`:
```swift
import XCTest
@testable import SketchCanvas

final class ToolSettingsTests: XCTestCase {
    var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testDefaultsMatchPenStyleDefaults() {
        let d = ToolSettings.defaults
        XCTAssertEqual(d.fountain,
                       ToolSettings.PenConfig(color: .black, width: PenStyle.fountain.defaultWidth))
        XCTAssertEqual(d.ballpoint,
                       ToolSettings.PenConfig(color: .black, width: PenStyle.ballpoint.defaultWidth))
        XCTAssertEqual(d.pencil,
                       ToolSettings.PenConfig(color: .black, width: PenStyle.pencil.defaultWidth))
        XCTAssertEqual(d.highlighter,
                       ToolSettings.PenConfig(color: PenStyle.highlighter.defaultColor,
                                              width: PenStyle.highlighter.defaultWidth))
        XCTAssertEqual(d.eraserMode, .stroke)
        XCTAssertEqual(d.eraserWidth, 20)
        XCTAssertEqual(d.selected, .pen(.fountain))
    }

    func testConfigForStyleReadsTheRightField() {
        let d = ToolSettings.defaults
        XCTAssertEqual(d.config(for: .fountain), d.fountain)
        XCTAssertEqual(d.config(for: .ballpoint), d.ballpoint)
        XCTAssertEqual(d.config(for: .pencil), d.pencil)
        XCTAssertEqual(d.config(for: .highlighter), d.highlighter)
    }

    func testSetConfigWritesTheRightField() {
        var s = ToolSettings.defaults
        let custom = ToolSettings.PenConfig(color: RGBAColor(red: 1, green: 0, blue: 0, alpha: 1),
                                            width: 9)
        s.setConfig(custom, for: .ballpoint)
        XCTAssertEqual(s.ballpoint, custom)
        XCTAssertEqual(s.config(for: .ballpoint), custom)
        // Other pens untouched.
        XCTAssertEqual(s.fountain, ToolSettings.defaults.fountain)
    }

    func testCodableRoundTrip() throws {
        var s = ToolSettings.defaults
        s.eraserMode = .pixel
        s.selected = .pen(.highlighter)
        s.setConfig(ToolSettings.PenConfig(color: RGBAColor(red: 0, green: 0, blue: 1, alpha: 1),
                                           width: 5), for: .pencil)
        let decoded = try JSONDecoder().decode(ToolSettings.self,
                                               from: try JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
    }

    func testStoreLoadReturnsDefaultsWhenMissing() {
        let url = tempDir.appendingPathComponent("missing-tools.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(ToolSettingsStore.load(from: url), ToolSettings.defaults)
    }

    func testStoreLoadReturnsDefaultsWhenCorrupt() throws {
        let url = tempDir.appendingPathComponent("corrupt-tools.json")
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(ToolSettingsStore.load(from: url), ToolSettings.defaults)
    }

    func testStoreSaveLoadRoundTrip() throws {
        let url = tempDir.appendingPathComponent("tools.json")
        var s = ToolSettings.defaults
        s.eraserWidth = 33
        s.selected = .eraser
        s.setConfig(ToolSettings.PenConfig(color: RGBAColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1),
                                           width: 7), for: .fountain)
        try ToolSettingsStore.save(s, to: url)
        XCTAssertEqual(ToolSettingsStore.load(from: url), s)
    }

    func testStoreSaveWritesPrettyJSON() throws {
        let url = tempDir.appendingPathComponent("pretty-tools.json")
        try ToolSettingsStore.save(.defaults, to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        // Pretty-printed JSON spans multiple lines.
        XCTAssertTrue(text.contains("\n"))
    }
}
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `cannot find 'ToolSettings' in scope`.

- [ ] **Step 3: Implement `ToolSettings.swift` and `ToolSettingsStore.swift`**

`Packages/SketchCanvas/Sources/SketchCanvas/ToolSettings.swift`:
```swift
import Foundation

/// App-global tool model (spec §4). Per-pen color/width are explicit fields
/// (not a `[PenStyle: PenConfig]` dictionary) so the persisted JSON is flat and
/// stable. Includes the eraser state and the last-selected tool.
public struct ToolSettings: Codable, Equatable, Sendable {
    public struct PenConfig: Codable, Equatable, Sendable {
        public var color: RGBAColor
        public var width: Double
        public init(color: RGBAColor, width: Double) {
            self.color = color
            self.width = width
        }
    }

    public var fountain: PenConfig
    public var ballpoint: PenConfig
    public var pencil: PenConfig
    public var highlighter: PenConfig
    public var eraserMode: EraserMode
    public var eraserWidth: Double
    public var selected: ToolSelection

    public init(fountain: PenConfig, ballpoint: PenConfig, pencil: PenConfig,
                highlighter: PenConfig, eraserMode: EraserMode, eraserWidth: Double,
                selected: ToolSelection) {
        self.fountain = fountain
        self.ballpoint = ballpoint
        self.pencil = pencil
        self.highlighter = highlighter
        self.eraserMode = eraserMode
        self.eraserWidth = eraserWidth
        self.selected = selected
    }

    /// Each pen seeded from its `PenStyle` defaults; eraser whole-stroke at width 20;
    /// fountain pen selected.
    public static var defaults: ToolSettings {
        func config(_ style: PenStyle) -> PenConfig {
            PenConfig(color: style.defaultColor, width: style.defaultWidth)
        }
        return ToolSettings(
            fountain: config(.fountain),
            ballpoint: config(.ballpoint),
            pencil: config(.pencil),
            highlighter: config(.highlighter),
            eraserMode: .stroke,
            eraserWidth: 20,
            selected: .pen(.fountain))
    }

    public func config(for style: PenStyle) -> PenConfig {
        switch style {
        case .fountain: fountain
        case .ballpoint: ballpoint
        case .pencil: pencil
        case .highlighter: highlighter
        }
    }

    public mutating func setConfig(_ config: PenConfig, for style: PenStyle) {
        switch style {
        case .fountain: fountain = config
        case .ballpoint: ballpoint = config
        case .pencil: pencil = config
        case .highlighter: highlighter = config
        }
    }
}
```

`Packages/SketchCanvas/Sources/SketchCanvas/ToolSettingsStore.swift`:
```swift
import Foundation

/// Loads/saves `ToolSettings` from a URL. Loading is total — any missing or
/// corrupt file yields `.defaults` so the app never launches without tools.
/// Saving is atomic, pretty-printed JSON (the app's `tools.json`, Task 19).
public enum ToolSettingsStore {
    public static func load(from url: URL) -> ToolSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(ToolSettings.self, from: data)
        else { return .defaults }
        return settings
    }

    public static func save(_ settings: ToolSettings, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'All tests' passed`, 24 tests (16 prior + 8 new).

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: ToolSettings model + atomic ToolSettingsStore with defaults fallback (P2-03)"
```


### Task 6: `FittedShape` + `idealizedPoints()`

The result type the `ShapeFitter` returns and the idealized point stream the app
re-strokes. Pure CoreGraphics, host-tested.

**Files:**
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/FittedShape.swift`
- Test: `Packages/SketchCanvas/Tests/SketchCanvasTests/FittedShapeTests.swift`

- [ ] **Step 1: Write the failing test**

`Packages/SketchCanvas/Tests/SketchCanvasTests/FittedShapeTests.swift`:
```swift
import XCTest
import CoreGraphics
@testable import SketchCanvas

final class FittedShapeTests: XCTestCase {
    func testLineIdealizedPointsAreEndpoints() {
        let shape = FittedShape.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 50))
        XCTAssertEqual(shape.idealizedPoints(), [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 50)])
    }

    func testArrowIdealizedPointsFormShaftPlusTwoBarbs() {
        let shape = FittedShape.arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0))
        let pts = shape.idealizedPoints()
        // shaft tip then two barbs returning to the tip: shaft start, tip, barb1, tip, barb2
        XCTAssertEqual(pts.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(pts.count, 5)
        XCTAssertEqual(pts[1], CGPoint(x: 100, y: 0))  // tip
        XCTAssertEqual(pts[3], CGPoint(x: 100, y: 0))  // back to tip between barbs
        // barbs sit behind the tip (smaller x) and on opposite sides of the shaft
        XCTAssertLessThan(pts[2].x, 100)
        XCTAssertLessThan(pts[4].x, 100)
        XCTAssertEqual(pts[2].y, -pts[4].y, accuracy: 0.0001)
    }

    func testRectangleIdealizedPointsCloseTheLoop() {
        let rect = CGRect(x: 10, y: 20, width: 100, height: 60)
        let pts = FittedShape.rectangle(rect).idealizedPoints()
        XCTAssertEqual(pts.count, 5)
        XCTAssertEqual(pts.first, pts.last)               // closed
        XCTAssertEqual(pts[0], CGPoint(x: 10, y: 20))     // top-left
        XCTAssertTrue(pts.contains(CGPoint(x: 110, y: 80))) // bottom-right corner present
    }

    func testEllipseIdealizedPointsAreClosedAndOnBounds() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        let pts = FittedShape.ellipse(in: rect).idealizedPoints()
        XCTAssertGreaterThanOrEqual(pts.count, 17)        // sampled ring
        XCTAssertEqual(pts.first, pts.last)               // closed
        let cx = 100.0, cy = 50.0, rx = 100.0, ry = 50.0
        for p in pts {                                    // each point lies on the ellipse
            let nx = (Double(p.x) - cx) / rx, ny = (Double(p.y) - cy) / ry
            XCTAssertEqual((nx * nx + ny * ny).squareRoot(), 1, accuracy: 0.0001)
        }
    }

    func testTriangleIdealizedPointsCloseTheLoop() {
        let verts = [CGPoint(x: 50, y: 0), CGPoint(x: 0, y: 100), CGPoint(x: 100, y: 100)]
        let pts = FittedShape.triangle(verts).idealizedPoints()
        XCTAssertEqual(pts.count, 4)
        XCTAssertEqual(Array(pts.prefix(3)), verts)
        XCTAssertEqual(pts.first, pts.last)
    }

    func testEquatable() {
        XCTAssertEqual(FittedShape.line(from: .zero, to: CGPoint(x: 1, y: 1)),
                       FittedShape.line(from: .zero, to: CGPoint(x: 1, y: 1)))
        XCTAssertNotEqual(FittedShape.line(from: .zero, to: CGPoint(x: 1, y: 1)),
                          FittedShape.rectangle(CGRect(x: 0, y: 0, width: 1, height: 1)))
    }
}
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `error: cannot find 'FittedShape' in scope`.

- [ ] **Step 3: Implement**

`Packages/SketchCanvas/Sources/SketchCanvas/FittedShape.swift`:
```swift
import Foundation
import CoreGraphics

/// The idealized primitive `ShapeFitter` recognizes for a freehand stroke.
public enum FittedShape: Equatable, Sendable {
    case line(from: CGPoint, to: CGPoint)
    case arrow(from: CGPoint, to: CGPoint)            // shaft start -> head tip
    case rectangle(CGRect)
    case ellipse(in: CGRect)
    case triangle([CGPoint])                          // exactly 3 vertices

    /// Number of segments used to approximate an ellipse as a polyline.
    private static let ellipseSegments = 48

    /// Points to re-stroke an idealized version. Closed shapes repeat the first
    /// point at the end so the re-stroked outline closes cleanly.
    public func idealizedPoints() -> [CGPoint] {
        switch self {
        case let .line(from, to):
            return [from, to]

        case let .arrow(from, to):
            // Shaft start -> tip, then two barbs each returning to the tip.
            let dx = to.x - from.x, dy = to.y - from.y
            let length = (dx * dx + dy * dy).squareRoot()
            guard length > 0 else { return [from, to] }
            let ux = dx / length, uy = dy / length            // unit shaft direction
            let nx = -uy, ny = ux                             // unit normal
            let headLength = min(length * 0.25, 28)
            let headWidth = headLength * 0.6
            // Base of the head, then symmetric barbs on either side.
            let baseX = to.x - ux * headLength, baseY = to.y - uy * headLength
            let barb1 = CGPoint(x: baseX + nx * headWidth, y: baseY + ny * headWidth)
            let barb2 = CGPoint(x: baseX - nx * headWidth, y: baseY - ny * headWidth)
            return [from, to, barb1, to, barb2]

        case let .rectangle(rect):
            let tl = CGPoint(x: rect.minX, y: rect.minY)
            let tr = CGPoint(x: rect.maxX, y: rect.minY)
            let br = CGPoint(x: rect.maxX, y: rect.maxY)
            let bl = CGPoint(x: rect.minX, y: rect.maxY)
            return [tl, tr, br, bl, tl]

        case let .ellipse(rect):
            let cx = rect.midX, cy = rect.midY
            let rx = rect.width / 2, ry = rect.height / 2
            var pts: [CGPoint] = []
            pts.reserveCapacity(Self.ellipseSegments + 1)
            for i in 0...Self.ellipseSegments {
                let theta = CGFloat(i) / CGFloat(Self.ellipseSegments) * 2 * .pi
                pts.append(CGPoint(x: cx + rx * cos(theta), y: cy + ry * sin(theta)))
            }
            return pts

        case let .triangle(verts):
            guard verts.count == 3 else { return verts }
            return [verts[0], verts[1], verts[2], verts[0]]
        }
    }
}
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'FittedShapeTests' passed`, 6 tests, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: FittedShape primitive + idealizedPoints re-stroke geometry (P2-10)"
```

---

### Task 7: `StrokeGeometry` helpers

The internal toolbox every fitter shares: arc-length resampling, bounding box,
closed-ness, dominant-corner detection, and perpendicular distance. `internal`,
tested via `@testable`. These are the building blocks the spec §6 names.

**Files:**
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/Geometry.swift`
- Test: `Packages/SketchCanvas/Tests/SketchCanvasTests/StrokeGeometryTests.swift`

- [ ] **Step 1: Write the failing test**

`Packages/SketchCanvas/Tests/SketchCanvasTests/StrokeGeometryTests.swift`:
```swift
import XCTest
import CoreGraphics
@testable import SketchCanvas

final class StrokeGeometryTests: XCTestCase {
    func testPathLengthSumsSegments() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 3, y: 4), CGPoint(x: 3, y: 14)]
        XCTAssertEqual(StrokeGeometry.pathLength(pts), 15, accuracy: 0.0001) // 5 + 10
    }

    func testPathLengthOfSinglePointIsZero() {
        XCTAssertEqual(StrokeGeometry.pathLength([CGPoint(x: 9, y: 9)]), 0)
        XCTAssertEqual(StrokeGeometry.pathLength([]), 0)
    }

    func testResampledHasRequestedCountAndEvenSpacing() {
        // A straight 100-long segment resampled to 11 points => spacing 10.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        let rs = StrokeGeometry.resampled(pts, count: 11)
        XCTAssertEqual(rs.count, 11)
        XCTAssertEqual(rs.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(rs.last, CGPoint(x: 100, y: 0))
        let deltas = zip(rs.dropFirst(), rs).map { $0.x - $1.x }
        XCTAssertTrue(deltas.allSatisfy { abs($0 - 10) < 0.001 })
    }

    func testResampledPreservesCornerArcLength() {
        // An L-shape: 30 right then 40 down (total 70). Resample to 8 => spacing 10.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0), CGPoint(x: 30, y: 40)]
        let rs = StrokeGeometry.resampled(pts, count: 8)
        XCTAssertEqual(rs.count, 8)
        // The 4th sample (arc-length 30) sits exactly at the corner.
        XCTAssertEqual(rs[3].x, 30, accuracy: 0.001)
        XCTAssertEqual(rs[3].y, 0, accuracy: 0.001)
    }

    func testBoundingBox() {
        let pts = [CGPoint(x: 5, y: -2), CGPoint(x: -1, y: 7), CGPoint(x: 3, y: 3)]
        XCTAssertEqual(StrokeGeometry.boundingBox(pts), CGRect(x: -1, y: -2, width: 6, height: 9))
    }

    func testIsClosedTrueWhenEndpointsNearlyMeet() {
        // Square-ish loop: ends 3 apart over a ~400 perimeter => closed.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100),
                   CGPoint(x: 0, y: 100), CGPoint(x: 2, y: 2)]
        XCTAssertTrue(StrokeGeometry.isClosed(pts, toleranceFraction: 0.18))
    }

    func testIsClosedFalseForOpenStroke() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]  // gap == length
        XCTAssertFalse(StrokeGeometry.isClosed(pts, toleranceFraction: 0.18))
    }

    func testPerpendicularDistance() {
        // Point (0,5) to the x-axis line (0,0)->(10,0) is 5.
        let d = StrokeGeometry.perpendicularDistance(CGPoint(x: 0, y: 5),
                                                     toLineFrom: CGPoint(x: 0, y: 0),
                                                     to: CGPoint(x: 10, y: 0))
        XCTAssertEqual(d, 5, accuracy: 0.0001)
    }

    func testPerpendicularDistanceDegenerateLineIsPointDistance() {
        let d = StrokeGeometry.perpendicularDistance(CGPoint(x: 3, y: 4),
                                                     toLineFrom: CGPoint(x: 0, y: 0),
                                                     to: CGPoint(x: 0, y: 0))
        XCTAssertEqual(d, 5, accuracy: 0.0001)
    }

    func testDominantCornersFindsFourForSquare() {
        // Hand-jittered ~24-point closed square => 4 corners.
        let square = TestStrokes.jitteredSquare
        let corners = StrokeGeometry.dominantCorners(square, maxCorners: 6)
        XCTAssertEqual(corners.count, 4)
    }

    func testDominantCornersFindsThreeForTriangle() {
        let corners = StrokeGeometry.dominantCorners(TestStrokes.jitteredTriangle, maxCorners: 6)
        XCTAssertEqual(corners.count, 3)
    }

    func testDominantCornersFewForSmoothCircle() {
        // A smooth ellipse has no sharp turns => fewer than 3 dominant corners.
        let corners = StrokeGeometry.dominantCorners(TestStrokes.jitteredCircle, maxCorners: 6)
        XCTAssertLessThan(corners.count, 3)
    }
}
```

And the shared golden point-sets used by this and the `ShapeFitter` tests — add a
new file `Packages/SketchCanvas/Tests/SketchCanvasTests/TestStrokes.swift`:
```swift
import CoreGraphics
import Foundation

/// Recorded / synthesized hand-jittered point sets used as golden inputs.
/// `jit` is a fixed deterministic jitter sequence so tests never flake.
enum TestStrokes {
    static let jit: [CGFloat] = [1, -2, 2, -1, 1, 3, -2, 1, -1, 2, -3, 1,
                                 2, -1, 1, -2, 3, -1, 1, -2, 2, 1, -1, 2]

    /// A wobbly straight segment from (0,0) to (200,0), small vertical noise.
    static let noisyLine: [CGPoint] = [
        CGPoint(x: 0, y: 0),   CGPoint(x: 20, y: 3),   CGPoint(x: 40, y: -2),
        CGPoint(x: 61, y: 4),  CGPoint(x: 80, y: -3),  CGPoint(x: 101, y: 2),
        CGPoint(x: 120, y: -1), CGPoint(x: 140, y: 3), CGPoint(x: 160, y: -2),
        CGPoint(x: 181, y: 1), CGPoint(x: 200, y: 0),
    ]

    /// ~24-point closed square, 200x200, hand jitter on every vertex.
    static let jitteredSquare: [CGPoint] = {
        var pts: [CGPoint] = []
        for i in 0..<6 { pts.append(CGPoint(x: CGFloat(i) * 40 + jit[i], y: jit[(i + 12) % 24])) }
        for i in 0..<6 { pts.append(CGPoint(x: 200 + jit[i], y: CGFloat(i) * 40 + jit[(i + 6) % 24])) }
        for i in 0..<6 { pts.append(CGPoint(x: 200 - CGFloat(i) * 40 + jit[i], y: 200 + jit[(i + 18) % 24])) }
        for i in 0..<6 { pts.append(CGPoint(x: jit[i], y: 200 - CGFloat(i) * 40 + jit[(i + 3) % 24])) }
        pts.append(pts[0])   // close the loop
        return pts
    }()

    /// Closed triangle: apex (100,0), bottom-left (0,180), bottom-right (200,180).
    static let jitteredTriangle: [CGPoint] = {
        let verts = [CGPoint(x: 100, y: 0), CGPoint(x: 0, y: 180), CGPoint(x: 200, y: 180)]
        var pts: [CGPoint] = []
        for e in 0..<3 {
            let a = verts[e], b = verts[(e + 1) % 3]
            for k in 0..<8 {
                let t = CGFloat(k) / 8.0
                pts.append(CGPoint(x: a.x + (b.x - a.x) * t + jit[(e * 8 + k) % 24] * 0.5,
                                   y: a.y + (b.y - a.y) * t + jit[(e * 8 + k + 5) % 24] * 0.5))
            }
        }
        pts.append(verts[0])
        return pts
    }()

    /// Closed near-circle, radius ~100 about (100,100), 24 jittered samples.
    static let jitteredCircle: [CGPoint] = {
        var pts: [CGPoint] = []
        for i in 0..<24 {
            let a = CGFloat(i) / 24.0 * 2 * .pi
            let r = 100 + jit[i]
            pts.append(CGPoint(x: 100 + r * cos(a), y: 100 + r * sin(a)))
        }
        pts.append(pts[0])
        return pts
    }()

    /// A chaotic open scribble — should never snap to a clean shape.
    static let scribble: [CGPoint] = {
        let seq: [CGFloat] = [10, -8, 15, -20, 30, 5, -25, 18, -12, 22, -30, 14, 9, -19,
                              26, -7, 11, -28, 20, -15, 17, -9, 24, -21, 13, -26, 8, -17, 29, -11]
        var pts: [CGPoint] = []
        var sx: CGFloat = 0, sy: CGFloat = 0
        for (i, d) in seq.enumerated() {
            sx += d
            sy += (i % 2 == 0 ? 1 : -1) * seq[(i + 7) % seq.count]
            pts.append(CGPoint(x: sx, y: sy))
        }
        return pts
    }()

    /// An open arrow: straight shaft (0,0)->(200,0) plus a two-barb head at the tip.
    static let arrow: [CGPoint] = {
        var pts: [CGPoint] = []
        for i in 0...10 { pts.append(CGPoint(x: CGFloat(i) * 20, y: jit[i % 24] * 0.3)) } // shaft
        for i in 1...3 { let t = CGFloat(i) / 3.0; pts.append(CGPoint(x: 200 - 25 * t, y: -15 * t)) }       // barb 1
        for i in 1...3 { let t = CGFloat(i) / 3.0; pts.append(CGPoint(x: 175 + 25 * t, y: -15 + 15 * t)) }  // back to tip
        for i in 1...3 { let t = CGFloat(i) / 3.0; pts.append(CGPoint(x: 200 - 25 * t, y: 15 * t)) }        // barb 2
        return pts
    }()
}
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `error: cannot find 'StrokeGeometry' in scope`.

- [ ] **Step 3: Implement**

`Packages/SketchCanvas/Sources/SketchCanvas/Geometry.swift`:
```swift
import Foundation
import CoreGraphics

/// Internal geometry toolbox shared by the `ShapeFitter` fitters. Pure, no state.
enum StrokeGeometry {
    /// Total polyline arc length.
    static func pathLength(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count > 1 else { return 0 }
        var sum: CGFloat = 0
        for i in 1..<pts.count {
            sum += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
        }
        return sum
    }

    /// Even arc-length resampling to exactly `count` points (endpoints preserved).
    static func resampled(_ pts: [CGPoint], count: Int) -> [CGPoint] {
        guard pts.count > 1, count > 1 else { return pts }
        let total = pathLength(pts)
        guard total > 0 else { return Array(repeating: pts[0], count: count) }
        let step = total / CGFloat(count - 1)
        var result: [CGPoint] = [pts[0]]
        result.reserveCapacity(count)
        var prev = pts[0]
        var i = 1
        var accumulated: CGFloat = 0
        while result.count < count - 1 && i < pts.count {
            let next = pts[i]
            let segLen = hypot(next.x - prev.x, next.y - prev.y)
            if segLen <= 0 { i += 1; prev = next; continue }
            if accumulated + segLen >= step {
                let need = step - accumulated
                let t = need / segLen
                let np = CGPoint(x: prev.x + (next.x - prev.x) * t,
                                 y: prev.y + (next.y - prev.y) * t)
                result.append(np)
                prev = np
                accumulated = 0
            } else {
                accumulated += segLen
                prev = next
                i += 1
            }
        }
        result.append(pts[pts.count - 1])
        return result
    }

    /// Axis-aligned bounding box of the points.
    static func boundingBox(_ pts: [CGPoint]) -> CGRect {
        guard let first = pts.first else { return .zero }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in pts.dropFirst() {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// True when the endpoint gap is small relative to the path length.
    static func isClosed(_ pts: [CGPoint], toleranceFraction: CGFloat) -> Bool {
        guard let a = pts.first, let b = pts.last else { return false }
        let length = pathLength(pts)
        guard length > 0 else { return false }
        return hypot(a.x - b.x, a.y - b.y) < toleranceFraction * length
    }

    /// Perpendicular distance from `p` to the infinite line through `a` and `b`.
    /// Degenerates to point distance when `a == b`.
    static func perpendicularDistance(_ p: CGPoint, toLineFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        if len == 0 { return hypot(p.x - a.x, p.y - a.y) }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / len
    }

    /// High-curvature vertices, strongest first, non-maximum suppressed.
    /// Resamples to a fixed resolution, measures the signed turning angle over a
    /// small window, then keeps local maxima above ~28°, up to `maxCorners`.
    static func dominantCorners(_ pts: [CGPoint], maxCorners: Int) -> [CGPoint] {
        guard pts.count >= 3, maxCorners > 0 else { return [] }
        let resolution = 64
        let rs = resampled(pts, count: resolution)
        let span = 3            // look this many samples back / forward
        var angles = [CGFloat](repeating: 0, count: rs.count)
        for i in 0..<rs.count {
            let a = rs[max(0, i - span)]
            let b = rs[i]
            let c = rs[min(rs.count - 1, i + span)]
            let v1 = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let v2 = CGPoint(x: c.x - b.x, y: c.y - b.y)
            let cross = v1.x * v2.y - v1.y * v2.x
            let dot = v1.x * v2.x + v1.y * v2.y
            angles[i] = abs(atan2(cross, dot))
        }
        let threshold: CGFloat = 0.5      // ~28.6 degrees
        let window = 4
        var candidates: [(index: Int, angle: CGFloat)] = []
        for i in 0..<rs.count {
            guard angles[i] >= threshold else { continue }
            var isLocalMax = true
            for j in max(0, i - window)...min(rs.count - 1, i + window) where angles[j] > angles[i] {
                isLocalMax = false
                break
            }
            if isLocalMax { candidates.append((i, angles[i])) }
        }
        candidates.sort { $0.angle > $1.angle }
        return candidates.prefix(maxCorners).map { rs[$0.index] }
    }
}
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'StrokeGeometryTests' passed`, 12 tests, 0 failures (plus the 6
`FittedShapeTests` from Task 6).

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: StrokeGeometry helpers (resample, corners, closed-ness) for ShapeFitter (P2-10)"
```

---

### Task 8: `ShapeFitter` line fit

First fitter and the `ShapeFitter` skeleton. A straight line is a total-least-squares
fit through the points; the residual is the average perpendicular distance to the
fitted segment. We add `Options` and a private `lineFit` here; later tasks extend the
same `ShapeFitter.swift` and `fit()` gains each shape one task at a time. Until then
`fit()` returns a line or nil.

**Files:**
- Create: `Packages/SketchCanvas/Sources/SketchCanvas/ShapeFitter.swift`
- Test: `Packages/SketchCanvas/Tests/SketchCanvasTests/ShapeFitterTests.swift`

- [ ] **Step 1: Write the failing test**

`Packages/SketchCanvas/Tests/SketchCanvasTests/ShapeFitterTests.swift`:
```swift
import XCTest
import CoreGraphics
@testable import SketchCanvas

final class ShapeFitterTests: XCTestCase {
    let fitter = ShapeFitter()

    func testNoisyStraightSegmentFitsLine() {
        guard case let .line(from, to)? = fitter.fit(points: TestStrokes.noisyLine) else {
            return XCTFail("expected a line")
        }
        // Endpoints projected onto the fitted axis: ~ (0,0) and (200,0).
        XCTAssertEqual(from.x, 0, accuracy: 4)
        XCTAssertEqual(from.y, 0, accuracy: 4)
        XCTAssertEqual(to.x, 200, accuracy: 4)
        XCTAssertEqual(to.y, 0, accuracy: 4)
    }

    func testVerticalSegmentFitsLine() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 2, y: 50), CGPoint(x: -1, y: 100),
                   CGPoint(x: 1, y: 150), CGPoint(x: 0, y: 200)]
        guard case let .line(from, to)? = fitter.fit(points: pts) else {
            return XCTFail("expected a line")
        }
        XCTAssertEqual(from.x, 0, accuracy: 3)
        XCTAssertEqual(to.x, 0, accuracy: 3)
        XCTAssertEqual(abs(to.y - from.y), 200, accuracy: 4)
    }

    func testTinyStrokeIsRejected() {
        // Below minPathLength (40) — not worth snapping.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 1), CGPoint(x: 10, y: 0)]
        XCTAssertNil(fitter.fit(points: pts))
    }

    func testEmptyAndSinglePointReturnNil() {
        XCTAssertNil(fitter.fit(points: []))
        XCTAssertNil(fitter.fit(points: [CGPoint(x: 1, y: 1)]))
    }
}
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `error: cannot find 'ShapeFitter' in scope`.

- [ ] **Step 3: Implement**

`Packages/SketchCanvas/Sources/SketchCanvas/ShapeFitter.swift`:
```swift
import Foundation
import CoreGraphics

public struct ShapeFitter {
    public struct Options: Sendable {
        public var closedToleranceFraction: CGFloat   // endpoint gap < this * pathLength => closed
        public var lineResidualTolerance: CGFloat     // max avg perp distance for a line
        public var shapeResidualTolerance: CGFloat    // max avg fit error (fraction of diagonal) for rect/ellipse/triangle
        public var minPathLength: CGFloat             // ignore tiny strokes

        public init(closedToleranceFraction: CGFloat = 0.18,
                    lineResidualTolerance: CGFloat = 6,
                    shapeResidualTolerance: CGFloat = 0.12,
                    minPathLength: CGFloat = 40) {
            self.closedToleranceFraction = closedToleranceFraction
            self.lineResidualTolerance = lineResidualTolerance
            self.shapeResidualTolerance = shapeResidualTolerance
            self.minPathLength = minPathLength
        }

        public static let `default` = Options()
    }

    public let options: Options

    public init(options: Options = .default) {
        self.options = options
    }

    /// Best-fit shape above threshold, or nil if the stroke should stay freehand.
    /// (Extended task-by-task; for now: a straight line or nil.)
    public func fit(points: [CGPoint]) -> FittedShape? {
        guard points.count >= 2 else { return nil }
        guard StrokeGeometry.pathLength(points) >= options.minPathLength else { return nil }

        if let (line, residual) = lineCandidate(points), residual <= options.lineResidualTolerance {
            return line
        }
        return nil
    }

    // MARK: - Line

    /// Total-least-squares line, returned as a `.line` between the projected
    /// endpoints, paired with the average perpendicular residual.
    func lineCandidate(_ points: [CGPoint]) -> (FittedShape, CGFloat)? {
        guard points.count >= 2 else { return nil }
        let (centroid, direction) = Self.totalLeastSquaresLine(points)
        let (a, b) = Self.projectEndpoints(points, through: centroid, direction: direction)
        guard a != b else { return nil }
        let residual = points
            .map { StrokeGeometry.perpendicularDistance($0, toLineFrom: a, to: b) }
            .reduce(0, +) / CGFloat(points.count)
        return (.line(from: a, to: b), residual)
    }

    /// Returns a point on the best-fit line (the centroid) and a unit direction.
    static func totalLeastSquaresLine(_ pts: [CGPoint]) -> (centroid: CGPoint, direction: CGPoint) {
        let n = CGFloat(pts.count)
        let mx = pts.map(\.x).reduce(0, +) / n
        let my = pts.map(\.y).reduce(0, +) / n
        var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
        for p in pts {
            let dx = p.x - mx, dy = p.y - my
            sxx += dx * dx; syy += dy * dy; sxy += dx * dy
        }
        // Orientation of the principal axis of the point scatter.
        let theta = 0.5 * atan2(2 * sxy, sxx - syy)
        return (CGPoint(x: mx, y: my), CGPoint(x: cos(theta), y: sin(theta)))
    }

    /// Projects every point onto the line and returns the two extreme projections.
    static func projectEndpoints(_ pts: [CGPoint], through c: CGPoint,
                                 direction d: CGPoint) -> (CGPoint, CGPoint) {
        func projection(_ p: CGPoint) -> CGFloat { (p.x - c.x) * d.x + (p.y - c.y) * d.y }
        let ts = pts.map(projection)
        let tmin = ts.min() ?? 0, tmax = ts.max() ?? 0
        return (CGPoint(x: c.x + d.x * tmin, y: c.y + d.y * tmin),
                CGPoint(x: c.x + d.x * tmax, y: c.y + d.y * tmax))
    }
}
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'ShapeFitterTests' passed`, 4 tests, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: ShapeFitter line fit via total least squares (P2-10)"
```

---

### Task 9: `ShapeFitter` rectangle fit

A rectangle is a closed stroke with four dominant corners that hug the axis-aligned
bounding box; its residual is the average distance from each point to the nearest
box edge, normalized by the box diagonal. We add `rectangleCandidate` and let `fit()`
prefer a closed rectangle over a (poor) line.

**Files:**
- Modify: `Packages/SketchCanvas/Sources/SketchCanvas/ShapeFitter.swift`
- Test: append to `Packages/SketchCanvas/Tests/SketchCanvasTests/ShapeFitterTests.swift`

- [ ] **Step 1: Write the failing test** (append inside `ShapeFitterTests`)

```swift
    func testJitteredSquareFitsRectangle() {
        guard case let .rectangle(rect)? = fitter.fit(points: TestStrokes.jitteredSquare) else {
            return XCTFail("expected a rectangle")
        }
        XCTAssertEqual(rect.minX, 0, accuracy: 6)
        XCTAssertEqual(rect.minY, 0, accuracy: 6)
        XCTAssertEqual(rect.width, 200, accuracy: 8)
        XCTAssertEqual(rect.height, 200, accuracy: 8)
    }

    func testRectangleCandidateRejectsOpenStroke() {
        // The noisy line is open and has no 4 corners — not a rectangle.
        XCTAssertNil(fitter.rectangleCandidate(TestStrokes.noisyLine))
    }
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `error: value of type 'ShapeFitter' has no member 'rectangleCandidate'`.

- [ ] **Step 3: Implement**

Extend `fit(points:)` — replace the body that returned only a line/nil with one that
tries a closed-shape rectangle first. Replace this block:
```swift
        if let (line, residual) = lineCandidate(points), residual <= options.lineResidualTolerance {
            return line
        }
        return nil
```
with:
```swift
        let closed = StrokeGeometry.isClosed(points, toleranceFraction: options.closedToleranceFraction)
        let diagonal = Self.diagonal(of: points)

        if closed, let (rect, residual) = rectangleCandidate(points),
           residual <= options.shapeResidualTolerance * diagonal {
            return rect
        }

        if let (line, residual) = lineCandidate(points), residual <= options.lineResidualTolerance {
            return line
        }
        return nil
```

Add these members to `ShapeFitter` (after `projectEndpoints`):
```swift
    // MARK: - Rectangle

    /// Axis-aligned rectangle from the bounding box, requiring four dominant
    /// corners, paired with the average point-to-nearest-edge residual.
    func rectangleCandidate(_ points: [CGPoint]) -> (FittedShape, CGFloat)? {
        let corners = StrokeGeometry.dominantCorners(points, maxCorners: 6)
        guard corners.count == 4 else { return nil }
        let box = StrokeGeometry.boundingBox(points)
        guard box.width > 0, box.height > 0 else { return nil }
        let residual = points
            .map { Self.distanceToRectEdges($0, box) }
            .reduce(0, +) / CGFloat(points.count)
        return (.rectangle(box), residual)
    }

    /// Distance from a point to the nearest of the four sides of `rect`.
    static func distanceToRectEdges(_ p: CGPoint, _ rect: CGRect) -> CGFloat {
        let dLeft = abs(p.x - rect.minX)
        let dRight = abs(p.x - rect.maxX)
        let dTop = abs(p.y - rect.minY)
        let dBottom = abs(p.y - rect.maxY)
        return min(min(dLeft, dRight), min(dTop, dBottom))
    }

    /// Bounding-box diagonal length, the normalization scale for shape residuals.
    static func diagonal(of points: [CGPoint]) -> CGFloat {
        let box = StrokeGeometry.boundingBox(points)
        return hypot(box.width, box.height)
    }
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'ShapeFitterTests' passed`, 6 tests, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: ShapeFitter rectangle fit via corner count + edge residual (P2-10)"
```

---

### Task 10: `ShapeFitter` ellipse fit

An ellipse is a closed stroke with few sharp corners whose points lie close to the
ellipse inscribed in the bounding box. The residual is the average `|r - 1|` in
normalized ellipse coordinates (1 on the boundary), scaled back to points by the mean
semi-axis. We require the ellipse residual to also beat the rectangle residual so a
square never reads as a circle.

**Files:**
- Modify: `Packages/SketchCanvas/Sources/SketchCanvas/ShapeFitter.swift`
- Test: append to `Packages/SketchCanvas/Tests/SketchCanvasTests/ShapeFitterTests.swift`

- [ ] **Step 1: Write the failing test** (append inside `ShapeFitterTests`)

```swift
    func testJitteredCircleFitsEllipse() {
        guard case let .ellipse(rect)? = fitter.fit(points: TestStrokes.jitteredCircle) else {
            return XCTFail("expected an ellipse")
        }
        XCTAssertEqual(rect.midX, 100, accuracy: 6)
        XCTAssertEqual(rect.midY, 100, accuracy: 6)
        XCTAssertEqual(rect.width, 200, accuracy: 12)
        XCTAssertEqual(rect.height, 200, accuracy: 12)
    }

    func testSquareDoesNotFitEllipse() {
        // A 4-corner square's ellipse residual loses to its rectangle residual.
        if case .ellipse? = fitter.fit(points: TestStrokes.jitteredSquare) {
            XCTFail("square must not snap to an ellipse")
        }
    }

    func testEllipseCandidateRejectsTriangle() {
        // Three sharp corners — has corners, so it is not a smooth ellipse.
        XCTAssertNil(fitter.ellipseCandidate(TestStrokes.jitteredTriangle))
    }
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `error: value of type 'ShapeFitter' has no member 'ellipseCandidate'`.

- [ ] **Step 3: Implement**

In `fit(points:)`, insert the ellipse branch between the rectangle branch and the line
branch. After the `if closed, let (rect, residual) = rectangleCandidate(...) { return rect }`
block, add:
```swift
        if closed, let (ellipse, residual) = ellipseCandidate(points),
           residual <= options.shapeResidualTolerance * diagonal {
            return ellipse
        }
```

Add these members to `ShapeFitter` (after `diagonal(of:)`):
```swift
    // MARK: - Ellipse

    /// Ellipse inscribed in the bounding box, requiring the stroke be smooth
    /// (fewer than 3 sharp corners), paired with the normalized radial residual
    /// scaled to points. Rejected if a rectangle fits the same points better.
    func ellipseCandidate(_ points: [CGPoint]) -> (FittedShape, CGFloat)? {
        let corners = StrokeGeometry.dominantCorners(points, maxCorners: 6)
        guard corners.count < 3 else { return nil }
        let box = StrokeGeometry.boundingBox(points)
        guard box.width > 0, box.height > 0 else { return nil }
        let ellipseResidual = Self.ellipseResidual(points, box)
        // A rectangle edge fit that is clearly better means this is a boxy shape.
        let rectResidual = points
            .map { Self.distanceToRectEdges($0, box) }
            .reduce(0, +) / CGFloat(points.count)
        guard ellipseResidual < rectResidual else { return nil }
        return (.ellipse(in: box), ellipseResidual)
    }

    /// Average distance (in points) of the stroke from the inscribed ellipse.
    static func ellipseResidual(_ points: [CGPoint], _ rect: CGRect) -> CGFloat {
        let cx = rect.midX, cy = rect.midY
        let rx = rect.width / 2, ry = rect.height / 2
        guard rx > 0, ry > 0 else { return .greatestFiniteMagnitude }
        var sum: CGFloat = 0
        for p in points {
            let nx = (p.x - cx) / rx, ny = (p.y - cy) / ry
            sum += abs(hypot(nx, ny) - 1)   // 0 on the boundary
        }
        return sum / CGFloat(points.count) * ((rx + ry) / 2)
    }
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'ShapeFitterTests' passed`, 9 tests, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: ShapeFitter ellipse fit via inscribed-ellipse residual (P2-10)"
```

---

### Task 11: `ShapeFitter` triangle fit

A triangle is a closed stroke with exactly three dominant corners; we snap to those
three vertices and score by how close every point sits to the nearest triangle edge.

**Files:**
- Modify: `Packages/SketchCanvas/Sources/SketchCanvas/ShapeFitter.swift`
- Test: append to `Packages/SketchCanvas/Tests/SketchCanvasTests/ShapeFitterTests.swift`

- [ ] **Step 1: Write the failing test** (append inside `ShapeFitterTests`)

```swift
    func testJitteredTriangleFitsTriangle() {
        guard case let .triangle(verts)? = fitter.fit(points: TestStrokes.jitteredTriangle) else {
            return XCTFail("expected a triangle")
        }
        XCTAssertEqual(verts.count, 3)
        // The three recovered vertices are near the apex and the two base corners.
        func near(_ target: CGPoint) -> Bool {
            verts.contains { hypot($0.x - target.x, $0.y - target.y) < 18 }
        }
        XCTAssertTrue(near(CGPoint(x: 100, y: 0)))    // apex
        XCTAssertTrue(near(CGPoint(x: 0, y: 180)))    // bottom-left
        XCTAssertTrue(near(CGPoint(x: 200, y: 180)))  // bottom-right
    }

    func testTriangleCandidateRejectsFourCorners() {
        XCTAssertNil(fitter.triangleCandidate(TestStrokes.jitteredSquare))
    }
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `error: value of type 'ShapeFitter' has no member 'triangleCandidate'`.

- [ ] **Step 3: Implement**

In `fit(points:)`, add the triangle branch right after the ellipse branch (still inside
the closed-shape region, before the line branch):
```swift
        if closed, let (triangle, residual) = triangleCandidate(points),
           residual <= options.shapeResidualTolerance * diagonal {
            return triangle
        }
```

Add these members to `ShapeFitter` (after `ellipseResidual`):
```swift
    // MARK: - Triangle

    /// Triangle through the three dominant corners (ordered along the stroke),
    /// paired with the average point-to-nearest-edge residual.
    func triangleCandidate(_ points: [CGPoint]) -> (FittedShape, CGFloat)? {
        let corners = StrokeGeometry.dominantCorners(points, maxCorners: 6)
        guard corners.count == 3 else { return nil }
        let ordered = Self.orderAlongStroke(corners, points: points)
        let residual = points
            .map { Self.distanceToPolygonEdges($0, ordered) }
            .reduce(0, +) / CGFloat(points.count)
        return (.triangle(ordered), residual)
    }

    /// Re-orders vertices by their first appearance along the stroke so the
    /// resulting polygon winds the same way the user drew it.
    static func orderAlongStroke(_ vertices: [CGPoint], points: [CGPoint]) -> [CGPoint] {
        func firstIndex(of v: CGPoint) -> Int {
            var bestIndex = 0
            var bestDistance = CGFloat.greatestFiniteMagnitude
            for (i, p) in points.enumerated() {
                let d = hypot(p.x - v.x, p.y - v.y)
                if d < bestDistance { bestDistance = d; bestIndex = i }
            }
            return bestIndex
        }
        return vertices.sorted { firstIndex(of: $0) < firstIndex(of: $1) }
    }

    /// Distance from a point to the nearest edge of a closed polygon.
    static func distanceToPolygonEdges(_ p: CGPoint, _ verts: [CGPoint]) -> CGFloat {
        guard verts.count >= 2 else { return .greatestFiniteMagnitude }
        var best = CGFloat.greatestFiniteMagnitude
        for i in 0..<verts.count {
            let a = verts[i], b = verts[(i + 1) % verts.count]
            best = min(best, distanceToSegment(p, a, b))
        }
        return best
    }

    /// Distance from a point to a finite segment a-b (clamped to the segment).
    static func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq == 0 { return hypot(p.x - a.x, p.y - a.y) }
        var t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq
        t = max(0, min(1, t))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'ShapeFitterTests' passed`, 11 tests, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: ShapeFitter triangle fit via 3-corner polygon residual (P2-10)"
```

---

### Task 12: `ShapeFitter` arrow + top-level `fit()` classification

The final fitter and the classification gate. An arrow is an **open** stroke whose
long straight shaft ends in a short two-barb head that deviates from the shaft line.
We split the resampled stroke into a shaft prefix and a head tail, require the shaft
to fit a line well and the head to be short but genuinely off-axis, and place the tip
at the shaft end nearest the head. The conservative rule (spec §6, deviation 6): if
the arrow heuristic is unsure, `fit()` falls back to a plain line rather than guess.
The top-level `fit()` now classifies across all five primitives and returns nil for
low-confidence input (the scribble negative).

**Files:**
- Modify: `Packages/SketchCanvas/Sources/SketchCanvas/ShapeFitter.swift`
- Test: append to `Packages/SketchCanvas/Tests/SketchCanvasTests/ShapeFitterTests.swift`

- [ ] **Step 1: Write the failing test** (append inside `ShapeFitterTests`)

```swift
    func testArrowFitsArrow() {
        guard case let .arrow(from, to)? = fitter.fit(points: TestStrokes.arrow) else {
            return XCTFail("expected an arrow")
        }
        XCTAssertEqual(from.x, 0, accuracy: 8)
        XCTAssertEqual(from.y, 0, accuracy: 8)
        // The tip lands at the shaft end nearest the head. Resampling places the
        // split slightly inside the head, so the projected tip is ~189–200 in x.
        XCTAssertGreaterThan(to.x, 180)          // clearly past the shaft midpoint, near the head
        XCTAssertEqual(to.y, 0, accuracy: 8)
        XCTAssertGreaterThan(to.x, from.x)       // points from tail toward the head
    }

    func testPlainLineNeverBecomesArrow() {
        // The noisy line has no deviating head — it must classify as .line, not .arrow.
        if case .arrow? = fitter.fit(points: TestStrokes.noisyLine) {
            XCTFail("a plain line must not snap to an arrow")
        }
        guard case .line? = fitter.fit(points: TestStrokes.noisyLine) else {
            return XCTFail("expected a line")
        }
    }

    func testScribbleReturnsNil() {
        // Chaotic open stroke: not a clean line, not closed, no arrow head => no snap.
        XCTAssertNil(fitter.fit(points: TestStrokes.scribble))
    }

    func testArrowCandidateRejectsClosedShape() {
        XCTAssertNil(fitter.arrowCandidate(TestStrokes.jitteredSquare))
    }
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchCanvas && swift test`
Expected: compile FAILURE — `error: value of type 'ShapeFitter' has no member 'arrowCandidate'`.

- [ ] **Step 3: Implement**

Replace the entire `fit(points:)` method with the final classifier that orders all five
fitters: closed shapes (rectangle, then triangle, then ellipse), then the open arrow,
then the plain line, then nil.
```swift
    /// Best-fit shape above threshold, or nil if the stroke should stay freehand.
    /// Closed strokes try rectangle/triangle/ellipse; open strokes try arrow then
    /// line. Arrow detection is conservative — uncertain arrows fall back to a line.
    public func fit(points: [CGPoint]) -> FittedShape? {
        guard points.count >= 2 else { return nil }
        guard StrokeGeometry.pathLength(points) >= options.minPathLength else { return nil }

        let closed = StrokeGeometry.isClosed(points, toleranceFraction: options.closedToleranceFraction)
        let diagonal = Self.diagonal(of: points)
        let shapeTolerance = options.shapeResidualTolerance * diagonal

        if closed {
            if let (rect, residual) = rectangleCandidate(points), residual <= shapeTolerance {
                return rect
            }
            if let (triangle, residual) = triangleCandidate(points), residual <= shapeTolerance {
                return triangle
            }
            if let (ellipse, residual) = ellipseCandidate(points), residual <= shapeTolerance {
                return ellipse
            }
            return nil
        }

        // Open stroke: an arrow takes priority over a bare line when its head is clear.
        if let arrow = arrowCandidate(points) {
            return arrow
        }
        if let (line, residual) = lineCandidate(points), residual <= options.lineResidualTolerance {
            return line
        }
        return nil
    }
```

Add the arrow fitter to `ShapeFitter` (after `distanceToSegment`):
```swift
    // MARK: - Arrow

    /// An arrow: a straight shaft prefix plus a short head tail that deviates
    /// from the shaft line. Returns nil (caller falls back to a line) unless a
    /// clean shaft + off-axis head is found.
    func arrowCandidate(_ points: [CGPoint]) -> FittedShape? {
        guard points.count >= 6 else { return nil }
        // Closed strokes are never arrows.
        guard !StrokeGeometry.isClosed(points, toleranceFraction: options.closedToleranceFraction)
        else { return nil }

        let resolution = 48
        let rs = StrokeGeometry.resampled(points, count: resolution)
        let total = StrokeGeometry.pathLength(rs)
        guard total > 0 else { return nil }

        let minHeadFraction: CGFloat = 0.08   // head must be a real feature
        let maxHeadFraction: CGFloat = 0.35   // but small vs. the shaft
        let minHeadDeviation: CGFloat = 12    // head must leave the shaft line

        var best: (shaft: [CGPoint], head: [CGPoint], shaftResidual: CGFloat)?

        let lower = Int(CGFloat(rs.count) * 0.45)
        let upper = Int(CGFloat(rs.count) * 0.90)
        guard lower < upper else { return nil }

        for j in lower...upper {
            let shaft = Array(rs[0...j])
            let head = Array(rs[j...])
            guard shaft.count >= 2, head.count >= 2 else { continue }

            let headFraction = StrokeGeometry.pathLength(head) / total
            guard headFraction >= minHeadFraction, headFraction <= maxHeadFraction else { continue }

            guard let (shaftLine, shaftResidual) = lineCandidate(shaft),
                  case let .line(a, b) = shaftLine,
                  shaftResidual <= options.lineResidualTolerance else { continue }

            // The head must actually peel away from the shaft's line.
            let headDeviation = head
                .map { StrokeGeometry.perpendicularDistance($0, toLineFrom: a, to: b) }
                .max() ?? 0
            guard headDeviation >= minHeadDeviation else { continue }

            if best == nil || shaftResidual < best!.shaftResidual {
                best = (shaft, head, shaftResidual)
            }
        }

        guard let result = best,
              let (shaftLine, _) = lineCandidate(result.shaft),
              case let .line(a, b) = shaftLine else { return nil }

        // Tip = the shaft endpoint nearest the head; tail = the other endpoint.
        let headCentroid = CGPoint(
            x: result.head.map(\.x).reduce(0, +) / CGFloat(result.head.count),
            y: result.head.map(\.y).reduce(0, +) / CGFloat(result.head.count))
        let aIsTip = hypot(a.x - headCentroid.x, a.y - headCentroid.y)
            < hypot(b.x - headCentroid.x, b.y - headCentroid.y)
        let tip = aIsTip ? a : b
        let tail = aIsTip ? b : a
        return .arrow(from: tail, to: tip)
    }
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchCanvas && swift test`
Expected: `Test Suite 'ShapeFitterTests' passed`, 15 tests, 0 failures. Whole package
green: `Test Suite 'All tests' passed` (FittedShape 6 + StrokeGeometry 12 + ShapeFitter 15).

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchCanvas
git commit -m "feat: ShapeFitter arrow detection + full shape classification with no-snap fallback (P2-10)"
```


### Task 13: `PageDrawingStore` — pure per-page drawing IO

**Files:**
- Create: `Packages/SketchbookFormat/Sources/SketchbookFormat/PageDrawingStore.swift`
- Test: `Packages/SketchbookFormat/Tests/SketchbookFormatTests/PageDrawingStoreTests.swift`

This is the pure persistence boundary the app-target `SketchbookDocument` (Task 15) delegates to: it reads, writes, creates, and deletes individual `pages/<uuid>.drawing` files using the *existing* path convention from `SketchbookPackage.pageFileURL(for:)`. No PencilKit, no UIKit — host-tested on temp dirs with strict red-green TDD.

- [ ] **Step 1: Write the failing tests**

`Packages/SketchbookFormat/Tests/SketchbookFormatTests/PageDrawingStoreTests.swift`:
```swift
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
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: compile FAILURE — `error: cannot find 'PageDrawingStore' in scope`.

- [ ] **Step 3: Implement `PageDrawingStore.swift`**

`Packages/SketchbookFormat/Sources/SketchbookFormat/PageDrawingStore.swift`:
```swift
import Foundation

/// Pure per-page drawing I/O for a `.sketchbook` package directory.
///
/// Reads/writes the individual `pages/<uuid>.drawing` files using the exact
/// path convention defined by `SketchbookPackage.pageFileURL(for:)`. The
/// app-target `SketchbookDocument` delegates all per-page filesystem access here
/// so the logic stays host-testable (no PencilKit / UIKit).
public struct PageDrawingStore: Sendable {
    public let packageURL: URL

    public init(packageURL: URL) {
        self.packageURL = packageURL
    }

    /// Reuses the canonical path convention. The manifest is never read by
    /// `pageFileURL(for:)`, so a throwaway placeholder is fine — we only need
    /// the URL math, and this keeps a single source of truth for the layout.
    private func pageFileURL(for pageID: UUID) -> URL {
        SketchbookPackage(url: packageURL, manifest: Self.placeholderManifest)
            .pageFileURL(for: pageID)
    }

    private var pagesURL: URL {
        packageURL.appendingPathComponent("pages", isDirectory: true)
    }

    private func ensurePagesDirectory() throws {
        try FileManager.default.createDirectory(at: pagesURL, withIntermediateDirectories: true)
    }

    /// Returns the page's drawing bytes. `Data()` if the file is empty *or* absent
    /// (an absent file is treated as a blank page); throws only if a present file
    /// is unreadable for another reason.
    public func drawingData(for pageID: UUID) throws -> Data {
        let url = pageFileURL(for: pageID)
        guard FileManager.default.fileExists(atPath: url.path) else { return Data() }
        return try Data(contentsOf: url)
    }

    /// Atomically writes `data` into `pages/<id>.drawing`, creating `pages/` if needed.
    public func writeDrawingData(_ data: Data, for pageID: UUID) throws {
        try ensurePagesDirectory()
        try data.write(to: pageFileURL(for: pageID), options: .atomic)
    }

    /// Writes an empty `pages/<id>.drawing` file (matches `SketchbookPackage.create`).
    public func createEmptyPageFile(for pageID: UUID) throws {
        try writeDrawingData(Data(), for: pageID)
    }

    /// Deletes `pages/<id>.drawing`; a no-op if the file is already absent.
    public func deletePageFile(for pageID: UUID) throws {
        let url = pageFileURL(for: pageID)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    private static let placeholderManifest = NotebookManifest.new(
        title: "",
        paper: PaperSpec(template: .blank, size: .a4, orientation: .portrait),
        cover: ""
    )
}
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: all tests pass, including the 10 new `PageDrawingStoreTests` cases (`testWriteThenReadRoundTrip`, `testWriteUsesSketchbookPackagePathConvention`, `testReadMissingFileReturnsEmptyData`, `testReadEmptyFileReturnsEmptyData`, `testCreateEmptyPageFileCreatesEmptyFileOnDisk`, `testCreateEmptyPageFileMakesPagesDirectoryWhenAbsent`, `testWriteCreatesPagesDirectoryWhenAbsent`, `testWriteOverwritesExisting`, `testDeletePageFileRemovesIt`, `testDeleteMissingFileIsNoOp`). Look for `Test Suite 'PageDrawingStoreTests' passed`.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchbookFormat
git commit -m "feat: PageDrawingStore pure per-page drawing IO (P2-12)"
```

---

### Task 14: `NotebookPagesEditor` (+ `PagesError`) — manifest page editing

**Files:**
- Create: `Packages/SketchbookFormat/Sources/SketchbookFormat/NotebookPagesEditor.swift`
- Test: `Packages/SketchbookFormat/Tests/SketchbookFormatTests/NotebookPagesEditorTests.swift`

`NotebookPagesEditor` is the pure add/insert/append/delete/move logic over a `NotebookManifest.pages` array, performing only the file IO that *must* accompany a structural change (creating an empty drawing on add; deleting the drawing on delete) via the `PageDrawingStore` from Task 13. Move is array-only (no file IO). The caller (`SketchbookDocument`, Task 15) persists the mutated manifest; the editor never writes the manifest itself. Host-tested on temp dirs, strict red-green TDD.

- [ ] **Step 1: Write the failing tests**

`Packages/SketchbookFormat/Tests/SketchbookFormatTests/NotebookPagesEditorTests.swift`:
```swift
import XCTest
@testable import SketchbookFormat

final class NotebookPagesEditorTests: XCTestCase {
    var tempDir: URL!
    var packageURL: URL!
    var store: PageDrawingStore!
    var manifest: NotebookManifest!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let paper = PaperSpec(template: .blank, size: .a4, orientation: .portrait)
        let pkg = try SketchbookPackage.create(in: tempDir, title: "Notes", paper: paper, cover: "gray")
        packageURL = pkg.url
        store = PageDrawingStore(packageURL: packageURL)
        manifest = pkg.manifest // starts with exactly one page (NotebookManifest.new)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func pageFileExists(_ id: UUID) -> Bool {
        let url = packageURL
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).drawing")
        return FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: - add (append)

    func testAppendPageAddsEntryAndCreatesFile() throws {
        XCTAssertEqual(manifest.pages.count, 1)
        let newID = try NotebookPagesEditor.addPage(to: &manifest, at: nil,
                                                    paperOverride: nil, store: store)
        XCTAssertEqual(manifest.pages.count, 2)
        XCTAssertEqual(manifest.pages.last?.id, newID)
        XCTAssertNil(manifest.pages.last?.paperOverride)
        XCTAssertTrue(pageFileExists(newID))
    }

    func testAddPageUsesProvidedID() throws {
        let id = UUID()
        let returned = try NotebookPagesEditor.addPage(to: &manifest, at: nil,
                                                       paperOverride: nil, store: store, id: id)
        XCTAssertEqual(returned, id)
        XCTAssertEqual(manifest.pages.last?.id, id)
    }

    func testAddPageStoresPaperOverride() throws {
        let override = PaperSpec(template: .grid, size: .letter, orientation: .landscape)
        let newID = try NotebookPagesEditor.addPage(to: &manifest, at: nil,
                                                    paperOverride: override, store: store)
        XCTAssertEqual(manifest.pages.last?.id, newID)
        XCTAssertEqual(manifest.pages.last?.paperOverride, override)
    }

    // MARK: - add (insert)

    func testInsertPageAtIndexZero() throws {
        let originalFirst = manifest.pages[0].id
        let newID = try NotebookPagesEditor.addPage(to: &manifest, at: 0,
                                                    paperOverride: nil, store: store)
        XCTAssertEqual(manifest.pages.count, 2)
        XCTAssertEqual(manifest.pages[0].id, newID)
        XCTAssertEqual(manifest.pages[1].id, originalFirst)
        XCTAssertTrue(pageFileExists(newID))
    }

    func testInsertPageAtMiddle() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        // pages now [a, b]; insert at 1 should land between them.
        let c = try NotebookPagesEditor.addPage(to: &manifest, at: 1, paperOverride: nil, store: store)
        XCTAssertEqual(manifest.pages.map(\.id), [a, c, b])
    }

    func testInsertAtCountAppends() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: manifest.pages.count,
                                                paperOverride: nil, store: store)
        XCTAssertEqual(manifest.pages.map(\.id), [a, b])
    }

    func testInsertAtBadIndexThrows() throws {
        XCTAssertThrowsError(try NotebookPagesEditor.addPage(to: &manifest, at: 5,
                                                             paperOverride: nil, store: store)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
        // Manifest must be untouched on failure.
        XCTAssertEqual(manifest.pages.count, 1)
    }

    func testInsertAtNegativeIndexThrows() throws {
        XCTAssertThrowsError(try NotebookPagesEditor.addPage(to: &manifest, at: -1,
                                                             paperOverride: nil, store: store)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
    }

    // MARK: - delete

    func testDeletePageRemovesEntryAndFile() throws {
        let extra = try NotebookPagesEditor.addPage(to: &manifest, at: nil,
                                                    paperOverride: nil, store: store)
        XCTAssertTrue(pageFileExists(extra))
        try NotebookPagesEditor.deletePage(from: &manifest, id: extra, store: store)
        XCTAssertEqual(manifest.pages.count, 1)
        XCTAssertFalse(manifest.pages.contains { $0.id == extra })
        XCTAssertFalse(pageFileExists(extra))
    }

    func testDeleteLastPageThrows() throws {
        let only = manifest.pages[0].id
        XCTAssertThrowsError(try NotebookPagesEditor.deletePage(from: &manifest, id: only,
                                                                store: store)) { error in
            XCTAssertEqual(error as? PagesError, .lastPage)
        }
        // The single page and its file must survive.
        XCTAssertEqual(manifest.pages.count, 1)
        XCTAssertTrue(pageFileExists(only))
    }

    func testDeleteUnknownIDThrows() throws {
        _ = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        XCTAssertThrowsError(try NotebookPagesEditor.deletePage(from: &manifest, id: UUID(),
                                                                store: store)) { error in
            XCTAssertEqual(error as? PagesError, .pageNotFound)
        }
        XCTAssertEqual(manifest.pages.count, 2)
    }

    // MARK: - move

    func testMovePageForward() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        let c = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        // [a, b, c] -> move 0 to 2 -> [b, c, a]
        try NotebookPagesEditor.movePage(in: &manifest, from: 0, to: 2)
        XCTAssertEqual(manifest.pages.map(\.id), [b, c, a])
    }

    func testMovePageBackward() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        let c = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        // [a, b, c] -> move 2 to 0 -> [c, a, b]
        try NotebookPagesEditor.movePage(in: &manifest, from: 2, to: 0)
        XCTAssertEqual(manifest.pages.map(\.id), [c, a, b])
    }

    func testMoveToSameIndexIsNoOp() throws {
        let a = manifest.pages[0].id
        let b = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        try NotebookPagesEditor.movePage(in: &manifest, from: 1, to: 1)
        XCTAssertEqual(manifest.pages.map(\.id), [a, b])
    }

    func testMoveBadFromIndexThrows() throws {
        _ = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        XCTAssertThrowsError(try NotebookPagesEditor.movePage(in: &manifest, from: 5, to: 0)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
    }

    func testMoveBadToIndexThrows() throws {
        _ = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        XCTAssertThrowsError(try NotebookPagesEditor.movePage(in: &manifest, from: 0, to: 5)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
        // Order unchanged on failure.
        XCTAssertEqual(manifest.pages.count, 2)
    }

    func testMoveNegativeIndexThrows() throws {
        _ = try NotebookPagesEditor.addPage(to: &manifest, at: nil, paperOverride: nil, store: store)
        XCTAssertThrowsError(try NotebookPagesEditor.movePage(in: &manifest, from: -1, to: 0)) { error in
            XCTAssertEqual(error as? PagesError, .badIndex)
        }
    }
}
```

- [ ] **Step 2: Run it, expect FAIL**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: compile FAILURE — `error: cannot find 'NotebookPagesEditor' in scope` (and `PagesError`).

- [ ] **Step 3: Implement `NotebookPagesEditor.swift`**

`Packages/SketchbookFormat/Sources/SketchbookFormat/NotebookPagesEditor.swift`:
```swift
import Foundation

/// Errors raised by page-structure edits on a `NotebookManifest`.
public enum PagesError: Error, Equatable {
    /// Attempted to delete the only remaining page.
    case lastPage
    /// An index argument was outside the valid range.
    case badIndex
    /// The given page id is not present in the manifest.
    case pageNotFound
}

/// Pure add/insert/append/delete/move logic over `NotebookManifest.pages`.
///
/// Performs the minimal file IO that must accompany a structural change
/// (create an empty drawing on add, delete the drawing on delete) via
/// `PageDrawingStore`. Move is array-only. The caller persists the mutated
/// manifest; the editor never writes the manifest itself.
public enum NotebookPagesEditor {

    /// Inserts a page entry at `index` (nil = append) and creates its empty
    /// drawing file. Returns the new page id. Throws `PagesError.badIndex` if
    /// `index` is out of `0...count`; the manifest is left untouched on failure.
    @discardableResult
    public static func addPage(to manifest: inout NotebookManifest, at index: Int?,
                               paperOverride: PaperSpec?, store: PageDrawingStore,
                               id: UUID = UUID()) throws -> UUID {
        let insertIndex = index ?? manifest.pages.count
        guard insertIndex >= 0, insertIndex <= manifest.pages.count else {
            throw PagesError.badIndex
        }
        let entry = NotebookManifest.PageEntry(id: id, paperOverride: paperOverride)
        // File first (matches the filesystem-as-truth ordering); if it fails we
        // throw before mutating the manifest.
        try store.createEmptyPageFile(for: id)
        manifest.pages.insert(entry, at: insertIndex)
        return id
    }

    /// Removes the page entry and its drawing file. Throws `PagesError.lastPage`
    /// if it is the only page, or `PagesError.pageNotFound` if `id` is unknown.
    public static func deletePage(from manifest: inout NotebookManifest, id: UUID,
                                  store: PageDrawingStore) throws {
        guard manifest.pages.count > 1 else { throw PagesError.lastPage }
        guard let removeIndex = manifest.pages.firstIndex(where: { $0.id == id }) else {
            throw PagesError.pageNotFound
        }
        try store.deletePageFile(for: id)
        manifest.pages.remove(at: removeIndex)
    }

    /// Reorders the page-entry array (no file IO). Throws `PagesError.badIndex`
    /// for any out-of-range index; the array is left untouched on failure.
    public static func movePage(in manifest: inout NotebookManifest, from: Int, to: Int) throws {
        let count = manifest.pages.count
        guard from >= 0, from < count, to >= 0, to < count else {
            throw PagesError.badIndex
        }
        guard from != to else { return }
        let entry = manifest.pages.remove(at: from)
        manifest.pages.insert(entry, at: to)
    }
}
```

- [ ] **Step 4: Run, expect PASS**

Run: `cd Packages/SketchbookFormat && swift test`
Expected: all tests pass, including the 18 new `NotebookPagesEditorTests` cases (append: `testAppendPageAddsEntryAndCreatesFile`, `testAddPageUsesProvidedID`, `testAddPageStoresPaperOverride`; insert: `testInsertPageAtIndexZero`, `testInsertPageAtMiddle`, `testInsertAtCountAppends`, `testInsertAtBadIndexThrows`, `testInsertAtNegativeIndexThrows`; delete: `testDeletePageRemovesEntryAndFile`, `testDeleteLastPageThrows`, `testDeleteUnknownIDThrows`; move: `testMovePageForward`, `testMovePageBackward`, `testMoveToSameIndexIsNoOp`, `testMoveBadFromIndexThrows`, `testMoveBadToIndexThrows`, `testMoveNegativeIndexThrows`). Look for `Test Suite 'NotebookPagesEditorTests' passed`.

- [ ] **Step 5: Commit**

```bash
git add Packages/SketchbookFormat
git commit -m "feat: NotebookPagesEditor add/insert/delete/move + PagesError (P2-12)"
```


### Task 15: `SketchbookDocument` (UIDocument, lazy per-page, dirty tracking, atomic incremental save)

`SketchbookDocument` is the `UIDocument` that Phase 1 deferred (Spec Notes §1, §3). It is a **🔧 glue task** — `UIDocument` is not host-unit-testable, so it is built and exercised through the app and the later `SketchUITests` critical-path. It delegates *all* pure IO to the host-tested `PageDrawingStore` (Task 13) and `NotebookPagesEditor` (Task 14): it keeps an in-memory cache of page drawing `Data`, a dirty-page set, reads pages lazily on demand, and overrides `read(from:)` / `contents(forType:)` / `writeContents(...)` to parse `manifest.json` only on open and to write **only dirty pages plus the manifest atomically** on save (P2-13, §10).

**Files:**
- Create: `App/PageView/SketchbookDocument.swift`

- [ ] **Step 1: Write the complete file**

```swift
import Foundation
import UIKit
import SketchbookFormat

/// The `.sketchbook` package as a `UIDocument` (Spec §10). It never loads all
/// pages: `read(from:)` parses only `manifest.json`, and page drawing bytes are
/// read on demand via `PageDrawingStore` and cached in memory. Saving writes
/// only the dirty pages plus the manifest, each atomically, so a 200-page
/// notebook autosaves a single edited page without rewriting the rest (P2-13).
@MainActor
final class SketchbookDocument: UIDocument {
    private(set) var manifest: NotebookManifest
    private var store: PageDrawingStore

    /// In-memory cache of page drawing data, keyed by page id. Absent = not yet read.
    private var drawingCache: [UUID: Data] = [:]
    /// Pages whose cached drawing differs from disk and must be written on save.
    private var dirtyPages: Set<UUID> = []
    /// True when the manifest (page list, paper, title, modifiedAt) must be rewritten.
    private var manifestDirty = false

    /// `manifest` is the one already parsed by `LibraryStore.openNotebook` so the
    /// document and the library agree on the page list without a second disk read.
    init(fileURL: URL, manifest: NotebookManifest) {
        self.manifest = manifest
        self.store = PageDrawingStore(packageURL: fileURL)
        super.init(fileURL: fileURL)
    }

    // MARK: - Lazy, cached per-page drawing access

    /// Page drawing bytes, read from disk on first access and cached. Returns
    /// empty `Data` if the page file is missing or unreadable (the page opens
    /// blank-but-editable; the file is never overwritten until the user draws).
    func drawingData(for pageID: UUID) -> Data {
        if let cached = drawingCache[pageID] { return cached }
        let data = (try? store.drawingData(for: pageID)) ?? Data()
        drawingCache[pageID] = data
        return data
    }

    /// Records a new drawing for a page: updates the cache, marks the page dirty,
    /// and bumps the change count so UIDocument schedules a debounced autosave.
    func setDrawingData(_ data: Data, for pageID: UUID) {
        guard drawingCache[pageID] != data else { return }
        drawingCache[pageID] = data
        dirtyPages.insert(pageID)
        updateChangeCount(.done)
    }

    // MARK: - Page operations (delegate to NotebookPagesEditor, then mark changed)

    @discardableResult
    func addPage(at index: Int?, paperOverride: PaperSpec?) -> UUID {
        let id = (try? NotebookPagesEditor.addPage(
            to: &manifest, at: index, paperOverride: paperOverride, store: store)) ?? UUID()
        drawingCache[id] = Data()
        manifestDirty = true
        updateChangeCount(.done)
        return id
    }

    func deletePage(id: UUID) {
        try? NotebookPagesEditor.deletePage(from: &manifest, id: id, store: store)
        drawingCache[id] = nil
        dirtyPages.remove(id)
        manifestDirty = true
        updateChangeCount(.done)
    }

    func movePage(from: Int, to: Int) {
        try? NotebookPagesEditor.movePage(in: &manifest, from: from, to: to)
        manifestDirty = true
        updateChangeCount(.done)
    }

    // MARK: - Per-page paper template (P2-12)

    func paperSpec(forPageAt index: Int) -> PaperSpec {
        guard manifest.pages.indices.contains(index) else { return manifest.paper }
        return manifest.pages[index].paperOverride ?? manifest.paper
    }

    func setPaperOverride(_ spec: PaperSpec?, forPageAt index: Int) {
        guard manifest.pages.indices.contains(index) else { return }
        manifest.pages[index].paperOverride = spec
        manifestDirty = true
        updateChangeCount(.done)
    }

    // MARK: - UIDocument read/write (package directory, no FileWrapper snapshot)

    /// Open: parse `manifest.json` only. Page drawings stay on disk until a page
    /// is shown (`drawingData(for:)`), so opening cost is O(manifest), not O(pages).
    override func read(from url: URL) throws {
        store = PageDrawingStore(packageURL: url)
        let pkg = try SketchbookPackage.open(at: url)
        manifest = pkg.manifest
        drawingCache.removeAll()
        dirtyPages.removeAll()
        manifestDirty = false
    }

    /// `UIDocument` requires a non-nil `contents` token; we manage the directory
    /// ourselves in `writeContents`, so the token is unused. Return an empty `Data`.
    override func contents(forType typeName: String) throws -> Any {
        Data()
    }

    /// Save: write only dirty pages and (if changed) the manifest, each atomically,
    /// into the existing package directory. Unchanged page files are left untouched.
    override func writeContents(_ contents: Any, to url: URL,
                                for saveOperation: UIDocument.SaveOperation,
                                originalContentsURL: URL?) throws {
        let target = PageDrawingStore(packageURL: url)
        let fm = FileManager.default
        // Ensure the package skeleton exists for first-time saves to a new URL.
        try fm.createDirectory(at: url.appendingPathComponent("pages", isDirectory: true),
                               withIntermediateDirectories: true)

        for pageID in dirtyPages {
            let data = drawingCache[pageID] ?? Data()
            try target.writeDrawingData(data, for: pageID)
        }
        dirtyPages.removeAll()

        if manifestDirty || saveOperation == .forCreating {
            var pkg = SketchbookPackage(url: url, manifest: manifest)
            try pkg.writeManifest()            // bumps modifiedAt and writes atomically
            manifest = pkg.manifest            // keep our copy's modifiedAt in sync
            manifestDirty = false
        }
    }
}
```

- [ ] **Step 2: Verify (build)**

Run:
```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
then build with the **run-sketchsketchsketch** skill (preferred), or fallback:
```bash
xcodebuild -scheme SketchSketchSketch -destination "platform=iOS Simulator,name=iPad Pro 13-inch (M5)" build
```
Expected: `BUILD SUCCEEDED`. (The file compiles against `PageDrawingStore`/`NotebookPagesEditor` from Tasks 13–14; nothing instantiates `SketchbookDocument` yet, so there is no runtime behavior to observe here. Acceptance: the type compiles under Swift 6 strict concurrency as `@MainActor`, and `read(from:)`/`writeContents` override without warnings.)

- [ ] **Step 3: Commit**

```bash
git add App/PageView/SketchbookDocument.swift
git commit -m "feat: SketchbookDocument UIDocument with lazy per-page cache and incremental atomic save (P2-13)"
```

---

### Task 16: `PaperBackgroundView` (UIKit paper renderer, dark-mode aware)

`PaperBackgroundView` is the UIKit twin of the SwiftUI `PaperCanvasView` (`App/Paper/PaperCanvasView.swift`). It renders a single page's paper template at native page-point size behind the `PKCanvasView` (which is transparent), so per-page templates (P2-12) and dark-mode inversion (X-06) reuse the Phase 1 `PaperGeometry` math. It is a **🔧 glue task** (UIKit `draw(_:)`), verified by building and visually inspecting the rendered page.

It mirrors `PaperCanvasView` exactly: same colors (`white` / `Color(white:0.12)` for paper; `Color(red:0.75,green:0.82,blue:0.92)` / `Color(white:0.30)` for lines), the same line widths (ruled 0.7, grid 0.5, dotted filled), and the same `PaperGeometry` helpers — but drawn in page coordinates (no aspect scaling: the view is laid out at `paper.renderSize`).

**Files:**
- Create: `App/PageView/PaperBackgroundView.swift`

- [ ] **Step 1: Write the complete file**

```swift
import UIKit
import SketchbookFormat

/// UIKit renderer for one page's paper template, drawn at native page-point size
/// in page coordinates (the hosting cell lays it out at `paper.renderSize`).
/// Mirrors the SwiftUI `PaperCanvasView`: same colors, line widths, and
/// `PaperGeometry` math, and inverts for dark mode (X-06). The `PKCanvasView`
/// on top is transparent, so changing `paper` re-skins the page without touching
/// ink (P2-12).
@MainActor
final class PaperBackgroundView: UIView {
    var paper: PaperSpec { didSet { setNeedsDisplay() } }
    /// Resolved custom-template image (PDF/PNG), supplied by the caller for `.custom`.
    var customImage: UIImage? { didSet { setNeedsDisplay() } }

    init(paper: PaperSpec) {
        self.paper = paper
        super.init(frame: CGRect(origin: .zero, size: paper.renderSize))
        isOpaque = true
        contentMode = .redraw
    }

    /// Pooled/recycled construction default (cells dequeue then `configure`/set `paper`).
    convenience init() {
        self.init(paper: PaperSpec(template: .blank, customRef: nil, size: .a4, orientation: .portrait))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }
    private var paperColor: UIColor { isDark ? UIColor(white: 0.12, alpha: 1) : .white }
    private var lineColor: UIColor {
        isDark ? UIColor(white: 0.30, alpha: 1)
               : UIColor(red: 0.75, green: 0.82, blue: 0.92, alpha: 1)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.userInterfaceStyle != previous?.userInterfaceStyle {
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let pageSize = paper.renderSize

        paperColor.setFill()
        ctx.fill(CGRect(origin: .zero, size: pageSize))

        switch paper.template {
        case .blank:
            break
        case .ruled:
            lineColor.setStroke()
            ctx.setLineWidth(0.7)
            for y in PaperGeometry.ruledLineYs(in: pageSize) {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: pageSize.width, y: y))
            }
            ctx.strokePath()
        case .grid:
            lineColor.setStroke()
            ctx.setLineWidth(0.5)
            let (xs, ys) = PaperGeometry.gridLines(in: pageSize)
            for x in xs {
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: pageSize.height))
            }
            for y in ys {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: pageSize.width, y: y))
            }
            ctx.strokePath()
        case .dotted:
            lineColor.setFill()
            let r = PaperGeometry.dotRadius
            for dot in PaperGeometry.dotPositions(in: pageSize) {
                ctx.fillEllipse(in: CGRect(x: dot.x - r, y: dot.y - r,
                                           width: r * 2, height: r * 2))
            }
        case .custom:
            if let image = customImage {
                image.draw(in: CGRect(origin: .zero, size: pageSize))
            }
        }
    }
}
```

- [ ] **Step 2: Verify (build)**

Run:
```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
then build via the **run-sketchsketchsketch** skill (preferred), or fallback:
```bash
xcodebuild -scheme SketchSketchSketch -destination "platform=iOS Simulator,name=iPad Pro 13-inch (M5)" build
```
Expected: `BUILD SUCCEEDED`. Acceptance (visual, confirmed once `PageCanvasView` hosts it in Task 17):
1. A `.ruled` page shows evenly spaced horizontal lines starting at `topMargin` (48 pt), matching the SwiftUI placeholder.
2. A `.grid` page shows a square grid; a `.dotted` page shows dot positions at grid intersections.
3. In dark mode the paper is near-black (`white 0.12`) and lines are `white 0.30`; in light mode paper is white and lines are the pale blue — identical to `PaperCanvasView`.
4. A `.custom` page draws `customImage` filling the page (nil image leaves plain paper).

- [ ] **Step 3: Commit**

```bash
git add App/PageView/PaperBackgroundView.swift
git commit -m "feat: PaperBackgroundView UIKit paper renderer mirroring PaperCanvasView (P2-12, X-06)"
```

---

### Task 17: `PageCanvasView` (PKCanvasView over PaperBackgroundView)

`PageCanvasView` is one editable page: a `PKCanvasView` laid over a `PaperBackgroundView`, both sized to the page. The canvas is **transparent** (`backgroundColor = .clear`, `isOpaque = false`) so the paper shows through. It loads ink via `PKDrawing(data:)`, reports every change through `onDrawingChanged` (emitting `canvas.drawing.dataRepresentation()`; the autosave coordinator in Task 30 debounces), and exposes hooks the later virtualization/undo/shape-snap tasks use: `apply(tool:)`, `setDrawingPolicy(_:)`, and `setSharedUndoManager(_:)` (which makes the canvas return the notebook-level manager from `undoManager`, per P2-09). **🔧 glue task**, verified by build + run.

The shared-undo override lives on a small `PKCanvasView` subclass (`SharedUndoCanvasView`) so `var undoManager` can be overridden to return the notebook-level manager (the verified mechanism for one deep history across pages).

**Files:**
- Create: `App/PageView/PageCanvasView.swift`

- [ ] **Step 1: Write the complete file**

```swift
import UIKit
import PencilKit
import SketchbookFormat

/// A `PKCanvasView` whose `undoManager` can be redirected to a shared,
/// notebook-level `UndoManager` so interactive strokes across every page feed
/// one deep undo history (P2-09). When no shared manager is set it falls back to
/// the responder chain's manager (default PencilKit behavior).
@MainActor
final class SharedUndoCanvasView: PKCanvasView {
    var sharedUndoManager: UndoManager?
    override var undoManager: UndoManager? { sharedUndoManager ?? super.undoManager }
}

/// One editable page: a transparent `PKCanvasView` over a `PaperBackgroundView`.
/// The paper renders the template (P2-12); the canvas holds the ink. Drawing
/// changes are reported on every change (the Task 30 coordinator debounces) so the document can autosave that page,
/// and stroke-end is reported for hold-to-snap shape detection (P2-10).
@MainActor
final class PageCanvasView: UIView {
    let canvas: PKCanvasView
    private let background: PaperBackgroundView
    private let typedCanvas: SharedUndoCanvasView

    /// Fires on every change; debounced by the autosave coordinator (Task 30).
    var onDrawingChanged: ((Data) -> Void)?
    /// Fires synchronously when the user lifts the pencil at a stroke's end.
    var onStrokeEnded: (() -> Void)?

    init(paper: PaperSpec) {
        let bg = PaperBackgroundView(paper: paper)
        let cv = SharedUndoCanvasView(frame: CGRect(origin: .zero, size: paper.renderSize))
        self.background = bg
        self.typedCanvas = cv
        self.canvas = cv
        super.init(frame: CGRect(origin: .zero, size: paper.renderSize))

        cv.backgroundColor = .clear
        cv.isOpaque = false
        // Page-scoped zoom (Task 23 sets scales); never wrap-and-scale the canvas.
        cv.minimumZoomScale = 1
        cv.maximumZoomScale = 1
        cv.drawingPolicy = .pencilOnly
        cv.delegate = self

        addSubview(bg)
        addSubview(cv)

        isAccessibilityElement = true
        accessibilityIdentifier = "pageCanvas"
    }

    /// Pooled/recycled construction default (cells dequeue then `configure`).
    convenience init() {
        self.init(paper: PaperSpec(template: .blank, customRef: nil, size: .a4, orientation: .portrait))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        background.frame = bounds
        canvas.frame = bounds
    }

    /// Sets the paper template, custom image, and initial ink for this page.
    /// A corrupt `.drawing` leaves the page blank-but-editable (Spec §12) without
    /// throwing — the bytes are preserved on disk because we never write back what
    /// we failed to read.
    func configure(paper: PaperSpec, customImage: UIImage?, drawingData: Data) {
        background.paper = paper
        background.customImage = customImage
        canvas.drawing = (try? PKDrawing(data: drawingData)) ?? PKDrawing()
        publishInkAccessibility()
    }

    func apply(tool: PKTool) {
        canvas.tool = tool
    }

    func setDrawingPolicy(_ policy: PKCanvasViewDrawingPolicy) {
        canvas.drawingPolicy = policy
    }

    /// Redirect this page's undo registrations to the shared notebook manager.
    func setSharedUndoManager(_ manager: UndoManager) {
        typedCanvas.sharedUndoManager = manager
    }

    /// Reflects whether the page currently holds ink, for UI tests / VoiceOver.
    func publishInkAccessibility() {
        accessibilityValue = canvas.drawing.bounds.isEmpty ? "empty" : "hasInk"
    }
}

extension PageCanvasView: PKCanvasViewDelegate {
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        onDrawingChanged?(canvas.drawing.dataRepresentation())
        publishInkAccessibility()
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        onStrokeEnded?()
    }
}
```

- [ ] **Step 2: Verify (build + run)**

Run:
```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
then build and launch on the simulator via the **run-sketchsketchsketch** skill (preferred), or fallback build:
```bash
xcodebuild -scheme SketchSketchSketch -destination "platform=iOS Simulator,name=iPad Pro 13-inch (M5)" build
```
Expected: `BUILD SUCCEEDED`. Acceptance (confirmed once a page hosts this view, fully exercised in Task 22; at this stage the build is the gate):
1. `PageCanvasView` compiles as `@MainActor` under strict concurrency; `canvasViewDrawingDidChange` fires `onDrawingChanged` immediately (the Task 30 coordinator debounces) and refreshes `accessibilityValue` via `publishInkAccessibility()`.
2. The canvas is transparent so a `PaperBackgroundView` placed behind it shows its template through the ink layer.
3. `configure(paper:customImage:drawingData:)` with empty `Data` yields an empty editable canvas; with valid `PKDrawing` bytes it restores the saved ink; with corrupt bytes it opens blank (no crash).
4. `apply(tool:)` sets `canvas.tool`; `setDrawingPolicy(.anyInput)` lets a finger draw and `.pencilOnly` makes a finger scroll instead.

- [ ] **Step 3: Commit**

```bash
git add App/PageView/PageCanvasView.swift
git commit -m "feat: PageCanvasView hosting transparent PKCanvasView over paper with per-change reporting (P2-01)"
```

---

### Task 18: `ToolApplier` + `UIColor`/`RGBAColor` glue

`ToolApplier` is the bridge from the pure `SketchCanvas` tool model to PencilKit tools: it maps a `ToolSettings` value to a concrete `PKTool` (an inking tool for the selected pen, or an eraser), and maps each `PenStyle` to its native `PKInkingTool.InkType` (fountain→`.fountainPen`, ballpoint→`.pen`, pencil→`.pencil`, highlighter→`.marker`). The `UIColor`/`RGBAColor` conversions live here as glue extensions. **🔧 glue task** (depends on UIKit/PencilKit types), verified by build + a tiny in-app smoke check.

The highlighter uses `.marker` with a translucent color; `PenStyle.defaultsToTranslucent` (true only for highlighter) is honored by the model's stored color, so `ToolApplier` just converts whatever color the settings hold — it does not force alpha.

**Files:**
- Create: `App/PageView/ToolApplier.swift`

- [ ] **Step 1: Write the complete file**

```swift
import UIKit
import PencilKit
import SketchCanvas

/// Maps the pure `SketchCanvas` tool model onto concrete PencilKit tools. The
/// app sets `canvasView.tool` directly (no `PKToolPicker`, per the design).
enum ToolApplier {
    /// The native ink type backing each pen style (verified against PencilKit).
    static func inkType(for style: PenStyle) -> PKInkingTool.InkType {
        switch style {
        case .fountain: return .fountainPen
        case .ballpoint: return .pen
        case .pencil: return .pencil
        case .highlighter: return .marker
        }
    }

    /// The `PKTool` for the currently selected tool in `settings`: an inking tool
    /// for a pen (color + width from that pen's config) or an eraser (mode + width).
    static func pkTool(for settings: ToolSettings) -> PKTool {
        switch settings.selected {
        case .pen(let style):
            let config = settings.config(for: style)
            let ink = PKInk(inkType(for: style), color: UIColor(config.color))
            return PKInkingTool(ink: ink, width: CGFloat(config.width))
        case .eraser:
            let eraserType: PKEraserTool.EraserType =
                settings.eraserMode == .pixel ? .bitmap : .vector
            return PKEraserTool(eraserType, width: CGFloat(settings.eraserWidth))
        }
    }
}

extension UIColor {
    /// Build a `UIColor` from the pure model color (sRGB, preserves alpha so the
    /// translucent highlighter renders correctly).
    convenience init(_ c: RGBAColor) {
        self.init(red: CGFloat(c.red), green: CGFloat(c.green),
                  blue: CGFloat(c.blue), alpha: CGFloat(c.alpha))
    }
}

extension RGBAColor {
    /// Read a `UIColor` back into the pure model. Converts through the extended
    /// sRGB component getter so colors chosen in `ColorPicker` round-trip.
    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
    }
}
```

- [ ] **Step 2: Verify (build + smoke)**

Run:
```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
then build via the **run-sketchsketchsketch** skill (preferred), or fallback:
```bash
xcodebuild -scheme SketchSketchSketch -destination "platform=iOS Simulator,name=iPad Pro 13-inch (M5)" build
```
Expected: `BUILD SUCCEEDED`. Acceptance (the mapping is exercised end-to-end once `ToolController` and a live canvas exist in Tasks 19/22; at this stage build is the gate, and the mapping is mechanically verifiable):
1. `ToolApplier.inkType(for:)` returns `.fountainPen` / `.pen` / `.pencil` / `.marker` for the four pens, in that order.
2. `pkTool(for: .defaults)` returns a `PKInkingTool` (selected is `.pen(.fountain)`) with the fountain config's color and width 3.
3. Selecting `.eraser` with `eraserMode == .pixel` yields a `PKEraserTool(.bitmap, ...)`; `.stroke` yields `.vector`.
4. `UIColor(RGBAColor.black)` is opaque black; `RGBAColor(UIColor(red:0.2,green:0.4,blue:0.6,alpha:0.3))` round-trips each component within floating-point tolerance, alpha preserved for the highlighter.

- [ ] **Step 3: Commit**

```bash
git add App/PageView/ToolApplier.swift
git commit -m "feat: ToolApplier maps SketchCanvas tool model to PencilKit tools + UIColor/RGBAColor glue (P2-02, P2-04)"
```


### Task 19: `ToolController` + app-global tool-settings persistence

`ToolController` is the `@MainActor ObservableObject` the toolbar binds to (§4). It
holds the live `ToolSettings`, exposes a computed `currentTool: PKTool` (via the
Task 18 `ToolApplier`), and persists every mutation **app-globally** to
`tools.json` in Application Support through `ToolSettingsStore` — debounced so a
flurry of width/color drags writes once. The settings URL is provided by
`AppModel.toolSettingsURL`, which is added here.

This is a glue task (🔧): `ToolController` imports PencilKit (for `currentTool: PKTool`)
and `AppModel` is an app-target type, so neither is host-unit-testable. The pure
load/save/round-trip logic it delegates to (`ToolSettingsStore`, `ToolSettings`) is
already host-tested in Task 5; this task wires those into an observable, debounced,
`@MainActor` shell and verifies it with a build.

**Files:**
- Create: `App/PageView/ToolController.swift`
- Modify: `App/AppModel.swift` (capture `root` as a stored property and add `var toolSettingsURL: URL`)

- [ ] **Step 1: Add `toolSettingsURL` to `AppModel`**

`AppModel.init` already computes a `root` URL (`Application Support/SketchSketchSketch`)
but only as a local. Promote it to a stored `let root: URL` and expose the
tool-settings file path off it. This is the single source of truth both
`ToolController` and (Task 29) `NotebookView` read.

In `App/AppModel.swift`, add the stored property just after `private(set) var indexStorageFellBack = false`:

```swift
    let store: LibraryStore
    private(set) var indexStorageFellBack = false
    let root: URL
```

Replace the local `let root = …` line inside `init()` so it assigns
the stored property instead of shadowing it:

```swift
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = appSupport.appendingPathComponent("SketchSketchSketch", isDirectory: true)
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
```

Then add this computed property after `refreshSidebar()` (just before the final
closing brace of the class):

```swift
    /// App-global tool settings file (`Application Support/SketchSketchSketch/tools.json`).
    /// Pens/eraser follow the user across notebooks (P2-03).
    var toolSettingsURL: URL {
        root.appendingPathComponent("tools.json")
    }
```

(`root` is computed before any use, and the remaining `init` body — `indexURL`,
`schema`, the container fallback, and `store = LibraryStore(rootURL: root, …)` —
is unchanged and still references the same `root`.)

- [ ] **Step 2: Write `ToolController.swift`**

`App/PageView/ToolController.swift`:

```swift
import Foundation
import Combine
import PencilKit
import SketchCanvas

/// App-global tool state for the custom toolbar (§4, P2-02/03/04). Holds the
/// live `ToolSettings`, maps it to a `PKTool`, and persists every change to
/// `tools.json` (debounced) so a user's pens follow them across notebooks.
@MainActor
final class ToolController: ObservableObject {
    @Published private(set) var settings: ToolSettings

    private let settingsURL: URL
    private var saveTask: Task<Void, Never>?
    private let saveDebounce: Duration

    init(settingsURL: URL, saveDebounce: Duration = .milliseconds(400)) {
        self.settingsURL = settingsURL
        self.saveDebounce = saveDebounce
        self.settings = ToolSettingsStore.load(from: settingsURL)
    }

    /// The PencilKit tool for the current selection (recomputed on every change).
    var currentTool: PKTool {
        ToolApplier.pkTool(for: settings)
    }

    // MARK: - Mutations

    func select(_ selection: ToolSelection) {
        guard settings.selected != selection else { return }
        settings.selected = selection
        scheduleSave()
    }

    func updatePen(_ style: PenStyle, color: RGBAColor?, width: Double?) {
        var config = settings.config(for: style)
        if let color { config.color = color }
        if let width { config.width = width }
        settings.setConfig(config, for: style)
        scheduleSave()
    }

    func updateEraser(mode: EraserMode?, width: Double?) {
        if let mode { settings.eraserMode = mode }
        if let width { settings.eraserWidth = width }
        scheduleSave()
    }

    // MARK: - Persistence

    /// Debounced atomic save. `objectWillChange` already fired via `@Published`,
    /// so the toolbar re-renders immediately; the disk write coalesces.
    private func scheduleSave() {
        saveTask?.cancel()
        let settings = settings
        let url = settingsURL
        let debounce = saveDebounce
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            try? ToolSettingsStore.save(settings, to: url)
            _ = self
        }
    }

    /// Writes immediately (e.g. on backgrounding); cancels any pending debounce.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        try? ToolSettingsStore.save(settings, to: settingsURL)
    }
}
```

- [ ] **Step 3: Verify — regenerate and build**

`ToolController` is new app-target source picked up by the `App` sources glob, so a
plain regenerate + build proves it compiles against the Task 5 model and the Task 18
`ToolApplier`.

Run:
```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
Then build with the **run-sketchsketchsketch** skill (preferred), or fall back to:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build
```
Expected: `BUILD SUCCEEDED`.

Acceptance checklist (code-level — `ToolController` has no UI of its own yet; it is
exercised on screen in Task 20):
1. `AppModel.toolSettingsURL` resolves to `…/Application Support/SketchSketchSketch/tools.json` (the same `root` the index uses).
2. A fresh `ToolController(settingsURL:)` with no file present loads `ToolSettings.defaults` (selected `.pen(.fountain)`) — no crash, no thrown error (`ToolSettingsStore.load` swallows missing/corrupt).
3. `currentTool` returns a `PKInkingTool` for a pen selection and a `PKEraserTool` for `.eraser` (via Task 18 `ToolApplier`).
4. `select`, `updatePen`, and `updateEraser` mutate `@Published settings` (toolbar would re-render) and schedule exactly one debounced write per quiet period.

- [ ] **Step 4: Commit**

```bash
git add App/PageView/ToolController.swift App/AppModel.swift
git commit -m "feat: ToolController app-global tool state + tools.json persistence (P2-03)"
```

---

### Task 20: `ToolbarView` — pens / eraser / color / width / undo (P2-02, P2-03, P2-04, P2-09)

The docked SwiftUI toolbar (§4). It binds to the Task 19 `ToolController` plus
undo/redo closures and a `pencilOnly` toggle (P2-05), and renders, left to right:
undo · redo · the four named pens · the eraser · color swatches + a full
`ColorPicker` · a width slider · the pencil-only toggle. Selecting a tool calls
`tools.select(_:)`; **tapping the already-selected tool reopens its settings
popover** (color/width for a pen, mode/width for the eraser). Every control carries
a VoiceOver label and uses Dynamic Type by default (X-07). Lasso/object tools are
out of scope but the layout leaves a trailing spot for them (§14).

This is a glue task (🔧): it is SwiftUI chrome driving the `ObservableObject`, not
host-unit-testable. It is verified by a build plus an on-device/simulator visual
checklist; the underlying state transitions are the host-tested `ToolSettings`
mutations from Task 5, driven through Task 19.

**Files:**
- Create: `App/PageView/ToolbarView.swift`

- [ ] **Step 1: Write `ToolbarView.swift`**

`App/PageView/ToolbarView.swift`:

```swift
import SwiftUI
import SketchCanvas

/// Docked custom toolbar driving `ToolController` (§4). No `PKToolPicker`.
/// Undo/redo, four named pens, both erasers, color + width, pencil-only toggle.
/// Tapping the selected tool reopens its settings popover. VoiceOver + Dynamic
/// Type on every control (X-07).
struct ToolbarView: View {
    @ObservedObject var tools: ToolController
    let canUndo: Bool
    let canRedo: Bool
    let onUndo: () -> Void
    let onRedo: () -> Void
    @Binding var pencilOnly: Bool
    /// Driven by the controller (e.g. Pencil double-tap → show palette); when set
    /// true, opens the selected tool's settings popover, then resets to false.
    @Binding var showColorPalette: Bool

    /// Which tool's settings popover is open (nil = none).
    @State private var settingsPopover: ToolSelection?

    private static let penOrder: [PenStyle] = [.fountain, .ballpoint, .pencil, .highlighter]

    var body: some View {
        HStack(spacing: 14) {
            undoRedoGroup
            Divider().frame(height: 28)
            penGroup
            eraserButton
            Divider().frame(height: 28)
            colorAndWidthGroup
            Spacer(minLength: 0)
            pencilOnlyToggle
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityIdentifier("notebookToolbar")
        .onChange(of: showColorPalette) { _, show in
            if show {
                settingsPopover = tools.settings.selected   // open the active tool's color/settings popover
                showColorPalette = false
            }
        }
    }

    // MARK: - Undo / redo (P2-09)

    private var undoRedoGroup: some View {
        HStack(spacing: 8) {
            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!canUndo)
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("undoButton")

            Button(action: onRedo) {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!canRedo)
            .accessibilityLabel("Redo")
            .accessibilityIdentifier("redoButton")
        }
        .font(.title3)
    }

    // MARK: - Pens (P2-02, P2-03)

    private var penGroup: some View {
        HStack(spacing: 8) {
            ForEach(Self.penOrder, id: \.self) { style in
                penButton(style)
            }
        }
    }

    private func penButton(_ style: PenStyle) -> some View {
        let selection = ToolSelection.pen(style)
        let isSelected = tools.settings.selected == selection
        return Button {
            if isSelected {
                settingsPopover = selection      // tap selected tool -> reopen settings
            } else {
                tools.select(selection)
            }
        } label: {
            Image(systemName: penSymbol(style))
                .font(.title2)
                .foregroundStyle(swiftUIColor(tools.settings.config(for: style).color))
                .padding(6)
                .background(isSelected ? Color.accentColor.opacity(0.2) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel(penName(style))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier(penIdentifier(style))
        .popover(isPresented: popoverBinding(for: selection)) {
            penSettingsPopover(style)
        }
    }

    // MARK: - Eraser (P2-04)

    private var eraserButton: some View {
        let selection = ToolSelection.eraser
        let isSelected = tools.settings.selected == selection
        return Button {
            if isSelected {
                settingsPopover = selection
            } else {
                tools.select(selection)
            }
        } label: {
            Image(systemName: "eraser")
                .font(.title2)
                .padding(6)
                .background(isSelected ? Color.accentColor.opacity(0.2) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel("Eraser")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("tool-eraser")
        .popover(isPresented: popoverBinding(for: selection)) {
            eraserSettingsPopover
        }
    }

    // MARK: - Inline color + width for the active pen (P2-03)

    @ViewBuilder
    private var colorAndWidthGroup: some View {
        switch tools.settings.selected {
        case .pen(let style):
            let config = tools.settings.config(for: style)
            HStack(spacing: 10) {
                ForEach(Self.swatches, id: \.self) { swatch in
                    swatchButton(swatch, for: style, current: config.color)
                }
                ColorPicker("Pen color",
                            selection: penColorBinding(style),
                            supportsOpacity: true)
                    .labelsHidden()
                    .accessibilityLabel("Pen color")
                    .accessibilityIdentifier("penColorPicker")
                Slider(value: penWidthBinding(style), in: 1...40)
                    .frame(width: 120)
                    .accessibilityLabel("Pen width")
                    .accessibilityValue("\(Int(config.width)) points")
                    .accessibilityIdentifier("penWidthSlider")
            }
        case .eraser:
            HStack(spacing: 10) {
                Picker("Eraser mode", selection: eraserModeBinding) {
                    Text("Stroke").tag(EraserMode.stroke)
                    Text("Pixel").tag(EraserMode.pixel)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
                .accessibilityLabel("Eraser mode")
                .accessibilityIdentifier("eraserModePicker")
                Slider(value: eraserWidthBinding, in: 5...60)
                    .frame(width: 120)
                    .accessibilityLabel("Eraser width")
                    .accessibilityValue("\(Int(tools.settings.eraserWidth)) points")
                    .accessibilityIdentifier("eraserWidthSlider")
            }
        }
    }

    // MARK: - Pencil-only (P2-05)

    private var pencilOnlyToggle: some View {
        Toggle(isOn: $pencilOnly) {
            Image(systemName: pencilOnly ? "applepencil" : "hand.draw")
        }
        .toggleStyle(.button)
        .accessibilityLabel(pencilOnly ? "Pencil only drawing" : "Finger and pencil drawing")
        .accessibilityIdentifier("pencilOnlyToggle")
    }

    // MARK: - Settings popovers

    private func penSettingsPopover(_ style: PenStyle) -> some View {
        let config = tools.settings.config(for: style)
        return VStack(alignment: .leading, spacing: 16) {
            Text(penName(style)).font(.headline)
            ColorPicker("Color", selection: penColorBinding(style), supportsOpacity: true)
            VStack(alignment: .leading) {
                Text("Width: \(Int(config.width)) pt")
                Slider(value: penWidthBinding(style), in: 1...40)
                    .accessibilityLabel("\(penName(style)) width")
            }
        }
        .padding(20)
        .frame(width: 280)
        .accessibilityIdentifier("penSettingsPopover")
    }

    private var eraserSettingsPopover: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Eraser").font(.headline)
            Picker("Mode", selection: eraserModeBinding) {
                Text("Whole stroke").tag(EraserMode.stroke)
                Text("Pixel").tag(EraserMode.pixel)
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading) {
                Text("Width: \(Int(tools.settings.eraserWidth)) pt")
                Slider(value: eraserWidthBinding, in: 5...60)
                    .accessibilityLabel("Eraser width")
            }
        }
        .padding(20)
        .frame(width: 280)
        .accessibilityIdentifier("eraserSettingsPopover")
    }

    // MARK: - Color swatches

    private static let swatches: [RGBAColor] = [
        RGBAColor(red: 0, green: 0, blue: 0),                 // black
        RGBAColor(red: 0.86, green: 0.13, blue: 0.13),        // red
        RGBAColor(red: 0.13, green: 0.45, blue: 0.86),        // blue
        RGBAColor(red: 0.13, green: 0.60, blue: 0.30),        // green
        RGBAColor(red: 0.95, green: 0.62, blue: 0.07)         // orange
    ]

    private func swatchButton(_ color: RGBAColor, for style: PenStyle,
                              current: RGBAColor) -> some View {
        let isCurrent = current.red == color.red && current.green == color.green
            && current.blue == color.blue
        return Button {
            tools.updatePen(style, color: color, width: nil)
        } label: {
            Circle()
                .fill(swiftUIColor(color))
                .frame(width: 24, height: 24)
                .overlay {
                    Circle().strokeBorder(isCurrent ? Color.primary : .clear, lineWidth: 2)
                }
        }
        .accessibilityLabel("\(swatchName(color)) ink")
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
        .accessibilityIdentifier("swatch_\(swatchName(color))")
    }

    // MARK: - Bindings

    private func popoverBinding(for selection: ToolSelection) -> Binding<Bool> {
        Binding(get: { settingsPopover == selection },
                set: { if !$0 { settingsPopover = nil } })
    }

    private func penColorBinding(_ style: PenStyle) -> Binding<Color> {
        Binding(
            get: { swiftUIColor(tools.settings.config(for: style).color) },
            set: { tools.updatePen(style, color: rgba(from: $0), width: nil) })
    }

    private func penWidthBinding(_ style: PenStyle) -> Binding<Double> {
        Binding(
            get: { tools.settings.config(for: style).width },
            set: { tools.updatePen(style, color: nil, width: $0) })
    }

    private var eraserModeBinding: Binding<EraserMode> {
        Binding(get: { tools.settings.eraserMode },
                set: { tools.updateEraser(mode: $0, width: nil) })
    }

    private var eraserWidthBinding: Binding<Double> {
        Binding(get: { tools.settings.eraserWidth },
                set: { tools.updateEraser(mode: nil, width: $0) })
    }

    // MARK: - Naming / color helpers

    private func penSymbol(_ style: PenStyle) -> String {
        switch style {
        case .fountain: "pencil.tip"
        case .ballpoint: "pencil"
        case .pencil: "pencil.and.scribble"
        case .highlighter: "highlighter"
        }
    }

    private func penName(_ style: PenStyle) -> String {
        switch style {
        case .fountain: "Fountain pen"
        case .ballpoint: "Ballpoint pen"
        case .pencil: "Pencil"
        case .highlighter: "Highlighter"
        }
    }

    private func penIdentifier(_ style: PenStyle) -> String {
        switch style {
        case .fountain: "tool-fountain"
        case .ballpoint: "tool-ballpoint"
        case .pencil: "tool-pencil"
        case .highlighter: "tool-highlighter"
        }
    }

    private func swatchName(_ color: RGBAColor) -> String {
        switch (color.red, color.green, color.blue) {
        case (0, 0, 0): "Black"
        case (0.86, 0.13, 0.13): "Red"
        case (0.13, 0.45, 0.86): "Blue"
        case (0.13, 0.60, 0.30): "Green"
        case (0.95, 0.62, 0.07): "Orange"
        default: "Custom"
        }
    }

    private func swiftUIColor(_ c: RGBAColor) -> Color {
        Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }

    private func rgba(from color: Color) -> RGBAColor {
        let resolved = color.resolve(in: EnvironmentValues())
        return RGBAColor(red: Double(resolved.red), green: Double(resolved.green),
                         blue: Double(resolved.blue), alpha: Double(resolved.opacity))
    }
}
```

- [ ] **Step 2: Verify — regenerate and build**

Run:
```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
Then build with the **run-sketchsketchsketch** skill (preferred), or fall back to:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build
```
Expected: `BUILD SUCCEEDED`.

`ToolbarView` is not yet wired into any screen (Task 22's `NotebookViewController`
hosts it), so to eyeball it now, temporarily add a preview at the bottom of the file
and run the app via the **run-sketchsketchsketch** skill, then remove it before
committing:

```swift
#Preview {
    struct Demo: View {
        @StateObject private var tools = ToolController(
            settingsURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("tools-preview.json"))
        @State private var pencilOnly = true
        @State private var showColorPalette = false
        var body: some View {
            ToolbarView(tools: tools, canUndo: true, canRedo: false,
                        onUndo: {}, onRedo: {}, pencilOnly: $pencilOnly,
                        showColorPalette: $showColorPalette)
        }
    }
    return Demo()
}
```

Acceptance checklist (observe in the preview / running app):
1. The bar shows, left to right: undo, redo, four pen glyphs (fountain/ballpoint/pencil/highlighter), an eraser, color swatches + a system `ColorPicker` well, a width slider, and a trailing pencil-only toggle.
2. Undo is enabled and redo is disabled (matching `canUndo: true, canRedo: false`); tapping them invokes the closures.
3. Tapping an **unselected** pen highlights it (accent background, `.isSelected` trait) and swaps the inline color/width controls to that pen's color and width.
4. Tapping the **already-selected** pen opens a settings popover with a `ColorPicker` and width slider; changing them updates the inline swatch highlight and slider live.
5. Selecting the eraser swaps the inline controls to a Stroke/Pixel segmented picker + width slider; tapping the selected eraser opens its mode/width popover.
6. Choosing a swatch or the `ColorPicker` updates the active pen's color; the slider updates its width; both persist (re-launching shows the same selection — Task 19's `tools.json`).
7. The pencil-only toggle flips its glyph between `applepencil` and `hand.draw`.
8. VoiceOver reads a distinct label for every control: "Undo", "Redo", each pen name, "Eraser", each swatch ("Black ink" …), "Pen color", "Pen width", "Eraser mode", "Eraser width", and the pencil-only state.

Remove the `#Preview` block before committing.

- [ ] **Step 3: Commit**

```bash
git add App/PageView/ToolbarView.swift
git commit -m "feat: custom SwiftUI toolbar - pens, eraser, color, width, undo (P2-02, P2-03, P2-04, P2-09)"
```


### Task 21: `PagePreviewCache` + `PageCell`

The virtualized collection needs two things before the controller can exist: an
in-memory LRU of rendered page previews (so an off-screen page shows its ink
without a live `PKCanvasView`), and a cell that can switch between a **live**
`PageCanvasView` (on-screen) and a **raster preview** (off-screen). Recycling a
live cell must flush a dirty page first (§3, §10). These are pure-UIKit glue;
they have no host-unit test (no app-unit-test target — see Spec Notes 4), so they
are verified by compiling into the app and exercised by Tasks 22–24 at runtime.

This task depends on `PageCanvasView` (Task 17) and `PaperBackgroundView`
(Task 16) already existing in `App/PageView/`.

**Files:**
- Create: `App/PageView/PagePreviewCache.swift`
- Create: `App/PageView/PageCell.swift`

- [ ] **Step 1: Write `App/PageView/PagePreviewCache.swift` in full**

```swift
import UIKit

/// In-memory LRU of rendered page previews, keyed by page id. Previews are a
/// regenerable cache (spec §10) — never written into the package. Bounded so a
/// 200-page notebook never pins hundreds of bitmaps in memory.
@MainActor
final class PagePreviewCache {
    private let capacity: Int
    private var images: [UUID: UIImage] = [:]
    /// Most-recently-used last.
    private var order: [UUID] = []

    init(capacity: Int = 24) {
        self.capacity = max(1, capacity)
    }

    func preview(for pageID: UUID) -> UIImage? {
        guard let image = images[pageID] else { return nil }
        touch(pageID)
        return image
    }

    func setPreview(_ image: UIImage, for pageID: UUID) {
        images[pageID] = image
        touch(pageID)
        evictIfNeeded()
    }

    func invalidate(_ pageID: UUID) {
        images[pageID] = nil
        order.removeAll { $0 == pageID }
    }

    func removeAll() {
        images.removeAll()
        order.removeAll()
    }

    private func touch(_ pageID: UUID) {
        order.removeAll { $0 == pageID }
        order.append(pageID)
    }

    private func evictIfNeeded() {
        while order.count > capacity {
            let victim = order.removeFirst()
            images[victim] = nil
        }
    }
}
```

- [ ] **Step 2: Write `App/PageView/PageCell.swift` in full**

```swift
import UIKit
import PencilKit
import SketchbookFormat

/// One row of the notebook collection. A cell is either **live** (hosts an
/// interactive `PageCanvasView` lent by the controller) or **preview** (a static
/// paper background + raster ink image). Recycling a live cell flushes its page
/// if dirty before the controller takes the live view back.
@MainActor
final class PageCell: UICollectionViewCell {
    static let reuseID = "PageCell"

    /// The live page currently mounted in this cell, if any. The controller owns
    /// the lifecycle; the cell only parents/un-parents the view.
    private(set) var liveView: PageCanvasView?

    /// The page id of the currently-mounted live view, captured at `showLive`.
    private(set) var livePageID: UUID?

    /// Called by the controller right before this cell is recycled so the live
    /// page can be saved if it changed. Set when a live view is mounted.
    var onFlush: ((UUID, Data) -> Void)?

    private let background = PaperBackgroundView()
    private let previewImageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        background.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.contentMode = .scaleToFill
        contentView.addSubview(background)
        contentView.addSubview(previewImageView)
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            background.topAnchor.constraint(equalTo: contentView.topAnchor),
            background.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            previewImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            previewImageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            previewImageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            previewImageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Mounts an interactive page. The controller is responsible for having
    /// configured `view` (paper, drawing) before handing it over.
    func showLive(_ view: PageCanvasView, pageID: UUID) {
        guard liveView !== view else { livePageID = pageID; return }
        flushIfDirty()
        liveView?.removeFromSuperview()
        previewImageView.isHidden = true
        previewImageView.image = nil
        background.isHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentView.topAnchor),
            view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        liveView = view
        livePageID = pageID
    }

    /// Shows a static preview: the paper template, with the cached ink image (if
    /// any) on top. A `nil` image is a blank page — still shows its paper.
    func showPreview(_ image: UIImage?, paper: PaperSpec, customImage: UIImage?) {
        flushIfDirty()
        liveView?.removeFromSuperview()
        liveView = nil
        livePageID = nil
        onFlush = nil
        background.paper = paper
        background.customImage = customImage
        background.isHidden = false
        previewImageView.image = image
        previewImageView.isHidden = (image == nil)
    }

    /// Re-skins this cell's paper in place (P2-12): forwards to the live page if
    /// mounted, otherwise updates the preview background.
    func updatePaper(_ paper: PaperSpec, customImage: UIImage?) {
        if let liveView {
            liveView.updatePaper(paper, customImage: customImage)
        } else {
            background.paper = paper
            background.customImage = customImage
        }
    }

    /// Saves the live page before recycling, then detaches the live view so the
    /// controller can re-lend it elsewhere.
    func flushIfDirty() {
        guard let live = liveView, let pageID = livePageID else { return }
        onFlush?(pageID, live.canvas.drawing.dataRepresentation())
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        flushIfDirty()
        liveView?.removeFromSuperview()
        liveView = nil
        livePageID = nil
        onFlush = nil
        previewImageView.image = nil
        previewImageView.isHidden = true
        background.isHidden = false
        background.customImage = nil
    }
}
```

- [ ] **Step 3: Verify it compiles into the app**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
Then build with the verified driver (preferred):
```bash
.claude/skills/run-sketchsketchsketch/run.sh sim
```
Fallback if the skill is unavailable:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build
```
Expected: `BUILD SUCCEEDED`. (Nothing references these two files yet, so the app
still shows the library; the only acceptance here is a clean compile under strict
concurrency — both types are `@MainActor`, all stored state is main-actor
isolated, and `PageCell` un/re-parents the lent `PageCanvasView` without copying
it.) Acceptance checklist:
1. Build succeeds with no Swift 6 concurrency diagnostics for the new files.
2. `PageCell.reuseID` and `showLive/showPreview/flushIfDirty` resolve.
3. `PagePreviewCache` capacity defaults to 24 and evicts LRU.

- [ ] **Step 4: Commit**

```bash
git add App/PageView/PagePreviewCache.swift App/PageView/PageCell.swift
git commit -m "feat: page preview LRU cache and dual-mode (live/raster) page cell (P2-07, P2-13)"
```

---

### Task 22: `NotebookViewController` — virtualized collection + lazy per-page load

The heart of P2-07 / P2-08 / P2-13. A vertical `UICollectionView`, one cell per
page. Visible cells host a live `PageCanvasView` (drawing data loaded lazily from
`SketchbookDocument.drawingData(for:)` only when the page scrolls into range);
off-screen cells render a cached raster preview (`PKDrawing.image`). A small live
pool is reused across cells. Drawing changes flow back to the document
(`setDrawingData`), which drives UIDocument autosave (Task 15). Zoom coordination,
the page indicator/thumbnails, and page ops come in Tasks 23–25; this task builds
the virtualization spine and lazy IO.

This task depends on `SketchbookDocument` (Task 15), `PageCanvasView` (Task 17),
`ToolController` (Task 19), `PageCell` + `PagePreviewCache` (Task 21).

**Files:**
- Create: `App/PageView/NotebookViewController.swift`

- [ ] **Step 1: Write `App/PageView/NotebookViewController.swift` in full**

```swift
import UIKit
import PencilKit
import PDFKit
import SketchbookFormat
import SketchLibrary

/// Virtualized vertical notebook: one collection-view row per page. Visible pages
/// are live `PageCanvasView`s (drawing loaded lazily); off-screen pages are cached
/// raster previews. Hosts the notebook-level undo manager (wired in Task 25) and,
/// later, the thumbnail navigator / page ops (Tasks 23–25).
@MainActor
final class NotebookViewController: UIViewController {
    let document: SketchbookDocument
    let tools: ToolController

    /// Notebook-level undo manager shared by every page canvas (spec §7). Page
    /// canvases override their own `undoManager` to return this one (Task 25).
    let notebookUndoManager = UndoManager()
    override var undoManager: UndoManager? { notebookUndoManager }
    override var canBecomeFirstResponder: Bool { true }

    private let previewCache = PagePreviewCache()

    /// A small pool of reusable live page views. Only visible pages get one; we
    /// keep a couple of spares so fast scrolling does not allocate canvases.
    private var livePool: [PageCanvasView] = []
    /// pageID -> the live view currently rendering it (subset of `livePool`).
    private var liveByPage: [UUID: PageCanvasView] = [:]
    private let maxLiveViews = 3

    /// Per-page paper render size in points (portrait/landscape applied).
    private var pageSize: CGSize { document.paperSpec(forPageAt: 0).renderSize }

    /// Horizontal inset so the page sits centered with margins like the placeholder.
    private let pageMargin: CGFloat = 24

    private(set) lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 28
        layout.sectionInset = UIEdgeInsets(top: 28, left: 0, bottom: 28, right: 0)
        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.backgroundColor = .systemGroupedBackground
        cv.alwaysBounceVertical = true
        cv.delaysContentTouches = false
        cv.register(PageCell.self, forCellWithReuseIdentifier: PageCell.reuseID)
        return cv
    }()

    init(document: SketchbookDocument, tools: ToolController) {
        self.document = document
        self.tools = tools
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    // MARK: - Page geometry

    /// Layout size for the page at `index`, scaled so the page fits the collection
    /// width minus margins, preserving the paper aspect ratio.
    func cellSize(forItemAt index: Int) -> CGSize {
        let paper = document.paperSpec(forPageAt: index)
        let native = paper.renderSize
        let availableWidth = max(1, collectionView.bounds.width - pageMargin * 2)
        let scale = availableWidth / native.width
        return CGSize(width: availableWidth, height: native.height * scale)
    }

    // MARK: - Live view pooling

    /// Returns a live view for `pageID`, configuring it from the document on first
    /// mount. Lazily reads the page's drawing data (P2-13) only here.
    func liveView(for pageID: UUID, at index: Int) -> PageCanvasView {
        if let existing = liveByPage[pageID] { return existing }

        let pageCanvas = dequeueLiveView()
        let paper = document.paperSpec(forPageAt: index)
        let data = document.drawingData(for: pageID)   // lazy read + cache (Task 15)
        pageCanvas.configure(paper: paper, customImage: customImage(for: paper), drawingData: data)
        pageCanvas.apply(tool: tools.currentTool)
        pageCanvas.setDrawingPolicy(.anyInput)
        pageCanvas.setSharedUndoManager(notebookUndoManager)
        pageCanvas.onDrawingChanged = { [weak self] newData in
            self?.handleDrawingChanged(pageID: pageID, data: newData)
        }
        liveByPage[pageID] = pageCanvas
        return pageCanvas
    }

    private func dequeueLiveView() -> PageCanvasView {
        if let spare = livePool.first(where: { spare in
            !liveByPage.values.contains(where: { $0 === spare })
        }) {
            return spare
        }
        let pageCanvas = PageCanvasView()
        livePool.append(pageCanvas)
        return pageCanvas
    }

    /// When a page scrolls off and its live view is reclaimed, snapshot a fresh
    /// preview and release the binding so the pool can reuse the view.
    func releaseLiveView(for pageID: UUID) {
        guard let view = liveByPage[pageID] else { return }
        flushIfDirty(pageID: pageID, view: view)
        if let image = view.canvas.drawing.previewImage() {
            previewCache.setPreview(image, for: pageID)
        }
        view.onDrawingChanged = nil
        liveByPage[pageID] = nil
    }

    // MARK: - Edit + autosave wiring

    /// Debounced-by-UIDocument: report the change to the document, which marks the
    /// page dirty and schedules autosave (Task 15 / §10). Invalidate the preview so
    /// the next off-screen render is fresh.
    private func handleDrawingChanged(pageID: UUID, data: Data) {
        document.setDrawingData(data, for: pageID)
        previewCache.invalidate(pageID)
    }

    /// Saves a live page if its in-memory drawing differs from the document's last
    /// known data, before the cell is recycled (§10).
    func flushIfDirty(pageID: UUID, view: PageCanvasView) {
        let current = view.canvas.drawing.dataRepresentation()
        if current != document.drawingData(for: pageID) {
            document.setDrawingData(current, for: pageID)
            previewCache.invalidate(pageID)
        }
    }

    // MARK: - Preview rendering for off-screen cells

    /// Preview image for an off-screen page: from the LRU if present, else rendered
    /// from the page's drawing data (read lazily) and cached.
    func previewImage(for pageID: UUID) -> UIImage? {
        if let cached = previewCache.preview(for: pageID) { return cached }
        let data = document.drawingData(for: pageID)
        guard !data.isEmpty, let drawing = try? PKDrawing(data: data),
              let image = drawing.previewImage() else { return nil }
        previewCache.setPreview(image, for: pageID)
        return image
    }

    // MARK: - Visible index

    var visiblePageIndex: Int {
        let mid = CGPoint(x: collectionView.bounds.midX,
                          y: collectionView.contentOffset.y + collectionView.bounds.midY)
        return collectionView.indexPathForItem(at: mid)?.item ?? 0
    }

    // MARK: - Shared helpers (used by Tasks 25–28)

    /// The currently-visible main-collection cell for the page at `index`, if any.
    func visibleCell(forPageAt index: Int) -> PageCell? {
        collectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? PageCell
    }

    /// Resolves a `.custom` paper template's image (PDF first page or raster) from
    /// the package; nil for non-custom templates or a missing reference.
    func customImage(for spec: PaperSpec) -> UIImage? {
        guard spec.template == .custom, let ref = spec.customRef else { return nil }
        let url = document.fileURL.appendingPathComponent(ref)
        if url.pathExtension.lowercased() == "pdf" {
            if let doc = PDFDocument(url: url), let page = doc.page(at: 0) {
                return page.thumbnail(of: spec.renderSize, for: .mediaBox)
            }
            return nil
        } else {
            return UIImage(contentsOfFile: url.path)
        }
    }

    /// Applies the current tool to every on-screen live canvas (after a tool change).
    func applyCurrentToolToVisibleCanvases() {
        let tool = tools.currentTool
        for cell in collectionView.visibleCells {
            (cell as? PageCell)?.liveView?.apply(tool: tool)
        }
    }
}

// MARK: - Data source

extension NotebookViewController: UICollectionViewDataSource {
    func collectionView(_ collectionView: UICollectionView,
                        numberOfItemsInSection section: Int) -> Int {
        document.manifest.pages.count
    }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PageCell.reuseID, for: indexPath) as! PageCell
        let index = indexPath.item
        let pageID = document.manifest.pages[index].id

        // Visible -> live; off-screen -> preview. UIKit calls cellForItemAt only
        // for (near-)visible cells, so mount live here and demote in didEndDisplaying.
        let live = liveView(for: pageID, at: index)
        cell.onFlush = { [weak self] pageID, data in
            self?.handleDrawingChanged(pageID: pageID, data: data)
        }
        cell.showLive(live, pageID: pageID)
        return cell
    }
}

// MARK: - Delegate / flow layout

extension NotebookViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        cellSize(forItemAt: indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView,
                        didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard indexPath.item < document.manifest.pages.count else { return }
        let pageID = document.manifest.pages[indexPath.item].id
        releaseLiveView(for: pageID)
        if let pageCell = cell as? PageCell {
            let paper = document.paperSpec(forPageAt: indexPath.item)
            pageCell.showPreview(previewImage(for: pageID), paper: paper, customImage: customImage(for: paper))
        }
    }
}

// MARK: - Drawing -> preview helper

extension PKDrawing {
    /// Rasterizes the drawing for an off-screen preview. Returns nil for an empty
    /// drawing (bounds is empty -> image(from:scale:) would be zero-sized).
    func previewImage() -> UIImage? {
        guard !bounds.isEmpty else { return nil }
        return image(from: bounds, scale: 0)
    }
}
```

- [ ] **Step 2: Verify it compiles into the app**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
Then build (preferred):
```bash
.claude/skills/run-sketchsketchsketch/run.sh sim
```
Fallback:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build
```
Expected: `BUILD SUCCEEDED`. The controller is not wired into a screen yet
(`NotebookView` arrives in Task 29), so the running app is unchanged. Acceptance
checklist (code review against this build):
1. `UICollectionViewDataSource` returns `document.manifest.pages.count` rows.
2. `cellForItemAt` mounts a **live** `PageCanvasView` and configures it via
   `document.drawingData(for:)` — i.e. drawing bytes are read **only** when a page
   is requested, never eagerly for all pages (P2-13 lazy IO).
3. `didEndDisplaying` releases the live view back to the pool, snapshots a preview
   into the LRU, and demotes the cell to a raster preview.
4. `handleDrawingChanged` routes edits to `document.setDrawingData` (drives
   autosave) and invalidates the stale preview.
5. Builds clean under `SWIFT_STRICT_CONCURRENCY: complete` (all `@MainActor`).

- [ ] **Step 3: Commit**

```bash
git add App/PageView/NotebookViewController.swift
git commit -m "feat: virtualized vertical notebook collection with lazy per-page load (P2-07, P2-13)"
```

---

### Task 23: Page-scoped zoom + outer-scroll gesture coordination

P2-08: pinch on the focused page zooms **that page's own `PKCanvasView`** (never
an outer scaled wrapper — that blurs ink). While a page is zoomed
(`zoomScale > 1`), the outer collection must stop scrolling vertically so the
canvas's own scroll view can pan within the zoomed page; pinching back to 1×
re-enables vertical paging. The coordination lives here, in the controller, by
observing each live page's zoom and toggling the collection's `isScrollEnabled`.

This task modifies the controller from Task 22. `PageCanvasView` already exposes
`canvas` (Task 17); its `PKCanvasView` is a `UIScrollView`, so we set
`minimumZoomScale`/`maximumZoomScale` and become its `delegate` to learn when the
zoom crosses 1×.

**Files:**
- Modify: `App/PageView/NotebookViewController.swift`

- [ ] **Step 1: Add zoom configuration when a live view is created**

In `liveView(for:at:)` (Task 22), after `pageCanvas.setSharedUndoManager(notebookUndoManager)`
and before `pageCanvas.onDrawingChanged = ...`, insert the zoom wiring:

```swift
        // Page-scoped zoom (P2-08): zoom lives on the page canvas, never an outer
        // wrapper. The controller is the scroll delegate so it can disable outer
        // paging while this page is magnified.
        pageCanvas.canvas.minimumZoomScale = 1
        pageCanvas.canvas.maximumZoomScale = 6
        pageCanvas.canvas.bouncesZoom = true
        pageCanvas.canvas.delegate = self
```

- [ ] **Step 2: When releasing a live view, restore its zoom and re-enable paging**

In `releaseLiveView(for:)` (Task 22), replace the line
`view.onDrawingChanged = nil` with:

```swift
        view.onDrawingChanged = nil
        view.canvas.delegate = nil
        if view.canvas.zoomScale != 1 {
            view.canvas.setZoomScale(1, animated: false)
        }
        recomputeOuterScrollEnabled()
```

- [ ] **Step 3: Add the zoom-coordination logic + `UIScrollViewDelegate` conformance**

Append this extension to `App/PageView/NotebookViewController.swift` (after the
`UICollectionViewDelegateFlowLayout` extension):

```swift
// MARK: - Page-scoped zoom coordination (P2-08)

extension NotebookViewController: UIScrollViewDelegate {
    /// The collection's own scroll view also reports through this delegate; only a
    /// page canvas zooms, so guard on `PKCanvasView`.
    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        guard scrollView is PKCanvasView else { return nil }
        return scrollView.subviews.first
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard scrollView is PKCanvasView else { return }
        recomputeOuterScrollEnabled()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView,
                                 with view: UIView?, atScale scale: CGFloat) {
        guard scrollView is PKCanvasView else { return }
        recomputeOuterScrollEnabled()
    }

    /// Outer vertical paging is enabled only when **no** live page is zoomed in.
    /// While any visible page has `zoomScale > 1`, that page's own scroll view owns
    /// panning; the collection freezes so a pinch-pan does not also page away.
    func recomputeOuterScrollEnabled() {
        let anyZoomed = liveByPage.values.contains { $0.canvas.zoomScale > 1.0001 }
        collectionView.isScrollEnabled = !anyZoomed
    }
}
```

- [ ] **Step 4: Verify build + acceptance**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
Build (preferred):
```bash
.claude/skills/run-sketchsketchsketch/run.sh sim
```
Fallback:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build
```
Expected: `BUILD SUCCEEDED`. The behavior is exercised once the screen is wired
(Task 29); the acceptance for now is the coordination contract is correct by
inspection:
1. Each live page canvas gets `minimumZoomScale = 1`, `maximumZoomScale = 6`, and
   the controller as its `UIScrollViewDelegate` — zoom lives on the page canvas,
   not an outer wrapper (so ink stays crisp, per the verified API note).
2. `viewForZooming` returns the canvas content view only for a `PKCanvasView`,
   never for the collection's own scroll view.
3. `recomputeOuterScrollEnabled` disables outer paging while any visible page is
   magnified, and re-enables it once every page is back at 1×.
4. Releasing a live view resets its zoom to 1× so a reused pooled view never
   carries a stale magnification into the next page.

Manual check to perform after Task 29 lands (record for later): pinch a page →
the page magnifies and the notebook stops scrolling vertically; pan within the
zoomed page works; pinch back to 1× → vertical paging resumes.

- [ ] **Step 5: Commit**

```bash
git add App/PageView/NotebookViewController.swift
git commit -m "feat: page-scoped zoom with outer-scroll gesture coordination (P2-08)"
```

---

### Task 24: Thumbnail navigator, page indicator, add/insert/delete + infinite-next-page

P2-07 navigation and page operations. Adds: a "page n of N" indicator that tracks
scrolling; a collapsible thumbnail navigator (a horizontal strip of page previews;
tap to scroll to a page); explicit **add at end**, **insert after current**, and
**delete current** operations (each routed through `SketchbookDocument` page ops
from Task 15 and registered for undo on the notebook-level `UndoManager`); and
**infinite next page** — auto-append a blank page when the user writes near the
bottom of the last page (default on).

This task modifies the controller from Tasks 22–23. It uses
`SketchbookDocument.addPage(at:paperOverride:)`, `deletePage(id:)` (Task 15) and
`notebookUndoManager` (Task 22). Page add/delete are programmatic mutations, so
they register undo manually (spec §7, FB7794075 mitigation).

**Files:**
- Modify: `App/PageView/NotebookViewController.swift`

- [ ] **Step 1: Add the page indicator + navigator chrome and a toggle**

Add these stored properties to `NotebookViewController` (just after
`private let pageMargin: CGFloat = 24`):

```swift
    /// "Page n of N" pill, bottom-trailing.
    private let pageIndicatorLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .footnote)   // Dynamic Type (X-07)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.backgroundColor = .secondarySystemBackground
        label.layer.cornerRadius = 12
        label.layer.masksToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isAccessibilityElement = true
        return label
    }()

    /// Horizontal thumbnail strip (collapsible) for fast navigation (P2-07).
    private lazy var navigator: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 8
        layout.sectionInset = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        layout.itemSize = CGSize(width: 54, height: 72)
        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.backgroundColor = .secondarySystemBackground
        cv.showsHorizontalScrollIndicator = false
        cv.register(PageCell.self, forCellWithReuseIdentifier: PageCell.reuseID)
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.isHidden = true
        cv.accessibilityIdentifier = "pageNavigator"
        return cv
    }()

    /// Whether infinite-next-page auto-append is on (default on, spec §3).
    var infiniteNextPageEnabled = true
    /// Guards against re-appending while one auto-append is already in flight.
    private var isAutoAppending = false
```

- [ ] **Step 2: Install chrome in `viewDidLoad`**

In `viewDidLoad()` (Task 22), after the `collectionView` constraints are
activated, append:

```swift
        navigator.dataSource = self
        navigator.delegate = self
        view.addSubview(navigator)
        view.addSubview(pageIndicatorLabel)
        NSLayoutConstraint.activate([
            navigator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navigator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            navigator.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            navigator.heightAnchor.constraint(equalToConstant: 88),
            pageIndicatorLabel.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            pageIndicatorLabel.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            pageIndicatorLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
            pageIndicatorLabel.heightAnchor.constraint(equalToConstant: 28),
        ])
        updatePageIndicator()
```

- [ ] **Step 3: Drive the page indicator from scrolling and disambiguate the two collections**

Because the controller is the data source for **both** the page collection and the
thumbnail navigator, every `UICollectionViewDataSource`/`Delegate` callback must
branch on which collection called it. Add this helper and the scroll/navigator
hooks. Append a new extension to the file:

```swift
// MARK: - Navigator, page indicator, page ops (P2-07)

extension NotebookViewController {
    /// Toggles the thumbnail strip (wired to a toolbar/menu action by NotebookView).
    func toggleNavigator() {
        navigator.isHidden.toggle()
        if !navigator.isHidden { navigator.reloadData() }
    }

    func updatePageIndicator() {
        let total = document.manifest.pages.count
        let current = min(visiblePageIndex + 1, total)
        pageIndicatorLabel.text = "  Page \(current) of \(total)  "
        pageIndicatorLabel.accessibilityLabel = "Page \(current) of \(total)"
    }

    /// Scrolls the main collection to a page and updates the indicator.
    func scrollToPage(_ index: Int, animated: Bool = true) {
        guard index >= 0, index < document.manifest.pages.count else { return }
        let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled
        collectionView.scrollToItem(at: IndexPath(item: index, section: 0),
                                    at: .top, animated: shouldAnimate)
        updatePageIndicator()
    }
}

// MARK: - Scroll tracking

extension NotebookViewController {
    /// `scrollViewDidScroll` also fires for page-canvas zoom scrolling and the
    /// navigator; only the main collection updates the indicator + triggers
    /// infinite-next-page.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        updatePageIndicator()
    }
}
```

- [ ] **Step 4: Make the navigator a second data source/delegate (reload, tap-to-scroll)**

The page collection's `cellForItemAt` / `sizeForItemAt` from Task 22 must now
branch for the navigator (the existing `numberOfItemsInSection` already serves
both collections — they share the same page count). Add navigator handling to
`cellForItemAt`, `sizeForItemAt`, and selection.

Replace the Task-22 `cellForItemAt` method with this branching version:

```swift
    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PageCell.reuseID, for: indexPath) as! PageCell
        let index = indexPath.item
        let pageID = document.manifest.pages[index].id
        let paper = document.paperSpec(forPageAt: index)

        if collectionView === navigator {
            // Thumbnails are always raster previews (never live canvases).
            cell.showPreview(previewImage(for: pageID), paper: paper, customImage: customImage(for: paper))
            cell.contentView.layer.borderWidth = (index == visiblePageIndex) ? 2 : 0.5
            cell.contentView.layer.borderColor = (index == visiblePageIndex)
                ? UIColor.tintColor.cgColor : UIColor.separator.cgColor
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = "Go to page \(index + 1)"
            return cell
        }

        // Main collection: live page.
        let live = liveView(for: pageID, at: index)
        cell.onFlush = { [weak self] pageID, data in
            self?.handleDrawingChanged(pageID: pageID, data: data)
        }
        cell.showLive(live, pageID: pageID)
        return cell
    }
```

And add the navigator branch to `sizeForItemAt` (replace the Task-22
`sizeForItemAt`):

```swift
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        if collectionView === navigator { return CGSize(width: 54, height: 72) }
        return cellSize(forItemAt: indexPath.item)
    }
```

Guard `didEndDisplaying` (Task 22) so it only demotes main-collection cells — add
this as its first line:

```swift
        guard collectionView === self.collectionView else { return }
```

Add tap-to-scroll selection (new method in the
`UICollectionViewDelegateFlowLayout` extension):

```swift
    func collectionView(_ collectionView: UICollectionView,
                        didSelectItemAt indexPath: IndexPath) {
        guard collectionView === navigator else { return }
        navigator.deselectItem(at: indexPath, animated: false)
        scrollToPage(indexPath.item)
    }
```

- [ ] **Step 5: Implement undoable add / insert / delete page ops**

Append to the "Navigator, page indicator, page ops" extension:

```swift
extension NotebookViewController {
    /// Adds a blank page at the end, registered for undo.
    func addPageAtEnd() {
        insertPage(at: nil)
    }

    /// Inserts a blank page right after the currently visible page.
    func insertPageAfterCurrent() {
        insertPage(at: visiblePageIndex + 1)
    }

    /// Shared insert: programmatic mutation, so register undo manually (spec §7).
    /// `index == nil` appends; otherwise inserts before `index`.
    private func insertPage(at index: Int?) {
        let mgr = notebookUndoManager
        let newID = document.addPage(at: index, paperOverride: nil)
        let insertedIndex = document.manifest.pages.firstIndex { $0.id == newID }
            ?? (document.manifest.pages.count - 1)
        reloadAfterPageChange(focus: insertedIndex)
        mgr.registerUndo(withTarget: self) { vc in
            vc.removePage(id: newID, registerRedo: true)
        }
        mgr.setActionName("Add Page")
    }

    /// Deletes the currently visible page (no-op if it is the only page).
    func deleteCurrentPage() {
        let index = visiblePageIndex
        guard document.manifest.pages.count > 1,
              index < document.manifest.pages.count else { return }
        let pageID = document.manifest.pages[index].id
        removePage(id: pageID, registerRedo: false)
    }

    /// Deletes a page by id and registers the inverse (re-create) for undo.
    private func removePage(id pageID: UUID, registerRedo: Bool) {
        guard let index = document.manifest.pages.firstIndex(where: { $0.id == pageID }),
              document.manifest.pages.count > 1 else { return }
        // Capture enough to recreate on undo: position and (currently in-memory) ink.
        let restoreIndex = index
        let restoredData = document.drawingData(for: pageID)
        let mgr = notebookUndoManager

        if let view = liveByPage[pageID] {
            view.onDrawingChanged = nil
            view.canvas.delegate = nil
            liveByPage[pageID] = nil
        }
        previewCache.invalidate(pageID)
        document.deletePage(id: pageID)
        reloadAfterPageChange(focus: min(restoreIndex, document.manifest.pages.count - 1))

        mgr.registerUndo(withTarget: self) { vc in
            let recreatedID = vc.document.addPage(at: restoreIndex, paperOverride: nil)
            vc.document.setDrawingData(restoredData, for: recreatedID)
            vc.reloadAfterPageChange(focus: restoreIndex)
            vc.notebookUndoManager.registerUndo(withTarget: vc) { vc2 in
                vc2.removePage(id: recreatedID, registerRedo: true)
            }
        }
        mgr.setActionName("Delete Page")
    }

    /// Reloads both collections after a page count change and re-centers.
    private func reloadAfterPageChange(focus index: Int) {
        collectionView.reloadData()
        navigator.reloadData()
        collectionView.layoutIfNeeded()
        scrollToPage(max(0, min(index, document.manifest.pages.count - 1)), animated: false)
        updatePageIndicator()
    }
}
```

- [ ] **Step 6: Infinite next page — auto-append when writing near the last page's bottom**

Infinite-next-page watches drawing changes on the **last** page: when new ink
lands within a bottom margin of that page, a blank page is appended. Replace the
`handleDrawingChanged(pageID:data:)` method from Task 22 with this version:

```swift
    private func handleDrawingChanged(pageID: UUID, data: Data) {
        document.setDrawingData(data, for: pageID)
        previewCache.invalidate(pageID)
        maybeAutoAppendPage(after: pageID, data: data)
    }

    /// If `pageID` is the last page and ink reaches near its bottom, append a fresh
    /// blank page (spec §3, default on). A user-driven structural change, but it is
    /// undoable like any add (it registers undo through `insertPage`).
    private func maybeAutoAppendPage(after pageID: UUID, data: Data) {
        guard infiniteNextPageEnabled, !isAutoAppending else { return }
        guard document.manifest.pages.last?.id == pageID else { return }
        guard !data.isEmpty, let drawing = try? PKDrawing(data: data),
              !drawing.bounds.isEmpty else { return }
        let pageHeight = document.paperSpec(forPageAt: document.manifest.pages.count - 1)
            .renderSize.height
        let bottomThreshold = pageHeight * 0.9   // within bottom 10%
        guard drawing.bounds.maxY >= bottomThreshold else { return }
        isAutoAppending = true
        insertPage(at: nil)   // append + undo registration
        isAutoAppending = false
    }
```

- [ ] **Step 7: Verify build + acceptance**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
Build (preferred):
```bash
.claude/skills/run-sketchsketchsketch/run.sh sim
```
Fallback:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build
```
Expected: `BUILD SUCCEEDED`. Acceptance (verified fully once the screen is wired
in Task 29; structural acceptance by inspection now):
1. The page indicator reads "Page n of N" and updates as the main collection
   scrolls; it ignores zoom/navigator scroll events (branches on `scrollView`).
2. The thumbnail navigator is a second `UICollectionView` sharing this data
   source; every callback branches on `=== navigator`; tapping a thumbnail scrolls
   the main collection to that page (`didSelectItemAt` → `scrollToPage`).
3. `addPageAtEnd`, `insertPageAfterCurrent`, and `deleteCurrentPage` go through
   `SketchbookDocument` page ops, reload both collections, and each registers an
   inverse on `notebookUndoManager` so a single ⌘Z reverts the structural change
   (delete restores position **and** ink).
4. `deleteCurrentPage` refuses to delete the only remaining page.
5. Infinite-next-page appends exactly one blank page when ink on the **last** page
   crosses the bottom-10% threshold, guarded by `isAutoAppending` so a burst of
   change events appends once, and only when `infiniteNextPageEnabled`.
6. Reduce Motion: with the system setting on, page scroll/reload is non-animated.

Manual check to record for after Task 29: add a page from the menu → a blank page
appears and "of N" increments; ⌘Z removes it; write to the bottom of the last
page → a new page auto-appends; open the thumbnail strip and tap a thumbnail →
the notebook jumps to that page.

- [ ] **Step 8: Commit**

```bash
git add App/PageView/NotebookViewController.swift
git commit -m "feat: thumbnail navigator, page indicator, undoable page ops, infinite next page (P2-07)"
```


### Task 25: Notebook-level `UndoManager` wiring (gestures / shortcuts / buttons) (P2-09, X-13)

One `UndoManager` is owned by `NotebookViewController` and shared by every page's `PKCanvasView` (each canvas overrides `var undoManager` to return it). Interactive strokes on any page therefore land in one deep, cross-page history. The same manager is reached by the system three-finger undo/redo gestures (automatic, because it sits in the responder chain), by `⌘Z` / `⇧⌘Z` (`UIKeyCommand`), and by the toolbar's undo/redo buttons. The toolbar's `canUndo` / `canRedo` and the key-command enablement track the manager via `NSUndoManager` notifications.

The shared-undo canvas subclass (`SharedUndoCanvasView`) and the `notebookUndoManager` / `override var undoManager` / `override var canBecomeFirstResponder` / `viewDidAppear` declarations already exist (Task 17 and Task 22). This task only **configures** the shared manager, adds the key commands and toolbar wiring, and appends `refreshUndoToolbarState()` to the existing `viewDidAppear`.

This task is a glue (🔧) task: PencilKit / UIKit, verified by build + manual run.

**Files:**
- Modify: `App/PageView/NotebookViewController.swift` (configure the shared `UndoManager`, add key commands + observers, drive toolbar enablement)

- [ ] **Step 1: Configure the shared manager and add change observers**

`PageCanvasView` (Task 17) already routes its `SharedUndoCanvasView` to the notebook manager via `setSharedUndoManager`, and `NotebookViewController` (Task 22) already owns `notebookUndoManager` and overrides `undoManager`. Configure the manager once in `viewDidLoad` (append to the existing `viewDidLoad`):

```swift
        notebookUndoManager.levelsOfUndo = 0          // unlimited depth (deep undo, X-13)
        notebookUndoManager.groupsByEvent = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(undoStateDidChange),
            name: .NSUndoManagerDidCloseUndoGroup, object: notebookUndoManager)
        NotificationCenter.default.addObserver(
            self, selector: #selector(undoStateDidChange),
            name: .NSUndoManagerDidUndoChange, object: notebookUndoManager)
        NotificationCenter.default.addObserver(
            self, selector: #selector(undoStateDidChange),
            name: .NSUndoManagerDidRedoChange, object: notebookUndoManager)
```

(Each live page canvas is already wired to `notebookUndoManager` in Task 22's
`liveView(for:at:)` via `pageCanvas.setSharedUndoManager(notebookUndoManager)`.)

- [ ] **Step 2: Add undo/redo intents, ⌘Z / ⇧⌘Z key commands, and toolbar enablement**

Append to `NotebookViewController`:

```swift
    // MARK: - Undo / redo (P2-09, X-13)

    /// Toolbar-button + key-command undo. The shared manager is the same one the
    /// three-finger system gesture targets, so all three paths stay in sync.
    @objc func performUndo() {
        if notebookUndoManager.canUndo { notebookUndoManager.undo() }
        refreshUndoToolbarState()
    }

    @objc func performRedo() {
        if notebookUndoManager.canRedo { notebookUndoManager.redo() }
        refreshUndoToolbarState()
    }

    @objc private func undoStateDidChange() { refreshUndoToolbarState() }

    /// Pushes the manager's current can-undo / can-redo into the SwiftUI toolbar.
    /// `onUndoStateChanged` is set by `NotebookView` when it builds the toolbar.
    func refreshUndoToolbarState() {
        onUndoStateChanged?(notebookUndoManager.canUndo, notebookUndoManager.canRedo)
    }

    var onUndoStateChanged: ((Bool, Bool) -> Void)?

    // `canBecomeFirstResponder` is already overridden to `true` in Task 22 (needed
    // for key commands + the 3-finger gestures).

    override var keyCommands: [UIKeyCommand]? {
        let undo = UIKeyCommand(input: "z", modifierFlags: .command,
                                action: #selector(performUndo))
        undo.title = "Undo"
        let redo = UIKeyCommand(input: "z", modifierFlags: [.command, .shift],
                                action: #selector(performRedo))
        redo.title = "Redo"
        if #available(iOS 15.0, *) {
            undo.wantsPriorityOverSystemBehavior = true
            redo.wantsPriorityOverSystemBehavior = true
        }
        return [undo, redo]
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(performUndo) { return notebookUndoManager.canUndo }
        if action == #selector(performRedo) { return notebookUndoManager.canRedo }
        return super.canPerformAction(action, withSender: sender)
    }
```

The controller already becomes first responder in the Task-22 `viewDidAppear`
(needed for key commands + 3-finger gestures). **Edit** that existing
`viewDidAppear` to append a single line so the toolbar's undo/redo enablement is
correct on first appearance:

```swift
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        refreshUndoToolbarState()   // <- appended in Task 25
    }
```

- [ ] **Step 3: Verify (build + run)**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
Then build & run with the verified driver (preferred):
```bash
.claude/skills/run-sketchsketchsketch/run.sh sim
```
Fallback if the skill is unavailable:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination "platform=iOS Simulator,name=iPad Pro 13-inch (M5)" build
```
Expected: `BUILD SUCCEEDED`, and the app launches into the library (look at `/tmp/sketch-sim.png`).

Acceptance checklist (open a notebook, then observe):
1. Draw three separate strokes on page 1. Tap the toolbar **undo** button three times — strokes disappear one at a time, newest first.
2. Tap the toolbar **redo** button three times — they reappear in order.
3. The undo button is disabled (greyed) when there is nothing to undo; the redo button is disabled when there is nothing to redo.
4. With a hardware keyboard attached, `⌘Z` undoes and `⇧⌘Z` redoes the same history.
5. The system **three-finger swipe-left** (undo) and **three-finger swipe-right** (redo) move through the same single history.
6. Scroll to page 2, draw a stroke there, scroll back to page 1: a single undo removes the page-2 stroke (one shared cross-page history), confirming every page canvas registers into `notebookUndoManager`.

- [ ] **Step 4: Commit**

```bash
git add App/PageView/NotebookViewController.swift
git commit -m "feat: notebook-level shared UndoManager wired to gestures, shortcuts, toolbar (P2-09)"
```

---

### Task 26: `ShapeSnapController` hold-to-snap integration (P2-10)

`ShapeSnapController` (contract) watches for stroke-end plus a brief hold. On hold, it samples the last stroke's points from `PKStrokePath`, runs the pure `ShapeFitter` (from `SketchCanvas`), and — only if a shape comes back — replaces that one `PKStroke` with `FittedShape.idealizedPoints()` re-stroked in the same ink, registered as a single undo step. The programmatic `drawing` edit does **not** auto-register, so it is wrapped in the `groupsByEvent` dance (FB7794075 mitigation, spec §6/§7).

Glue (🔧) task: PencilKit replacement + manual undo, verified by build + manual run.

**Files:**
- Create: `App/PageView/ShapeSnapController.swift`
- Modify: `App/PageView/NotebookViewController.swift` (own a `ShapeSnapController`, forward each live page's `onStrokeEnded`)

- [ ] **Step 1: Write `ShapeSnapController`**

Create `App/PageView/ShapeSnapController.swift`:

```swift
import UIKit
import PencilKit
import SketchCanvas

/// Hold-to-snap shape assistance (P2-10). After a stroke ends, if the user
/// dwells briefly (`holdDelay`), the just-drawn stroke is fed to `ShapeFitter`.
/// A recognized shape replaces the freehand stroke with an idealized one in the
/// same ink, registered as ONE undo step. Programmatic `drawing` edits don't
/// auto-register and can corrupt the manager (FB7794075), so the swap is wrapped
/// in a manual undo group (spec §6/§7).
@MainActor
final class ShapeSnapController {
    private let fitter: ShapeFitter
    /// Hold this long after a stroke ends before attempting a snap.
    var holdDelay: TimeInterval = 0.45
    /// How finely we sample the candidate stroke's path, in points.
    private let sampleSpacing: CGFloat = 2

    private var pendingTimer: Timer?

    init(fitter: ShapeFitter = ShapeFitter()) {
        self.fitter = fitter
    }

    /// Call from the page canvas's stroke-end hook. Starts (or restarts) the hold
    /// timer; if no further stroke arrives within `holdDelay`, the last stroke is
    /// snapped. A new stroke before the timer fires cancels the pending snap.
    func handleStrokeEnded(on canvas: PKCanvasView, undoManager: UndoManager) {
        pendingTimer?.invalidate()
        pendingTimer = Timer.scheduledTimer(withTimeInterval: holdDelay, repeats: false) {
            [weak self, weak canvas] _ in
            MainActor.assumeIsolated {
                guard let self, let canvas else { return }
                self.attemptSnap(on: canvas, undoManager: undoManager)
            }
        }
    }

    /// Cancels any pending snap (e.g. when the user lifts to a different tool).
    func cancelPending() {
        pendingTimer?.invalidate()
        pendingTimer = nil
    }

    private func attemptSnap(on canvas: PKCanvasView, undoManager: UndoManager) {
        pendingTimer = nil
        let drawing = canvas.drawing
        guard let last = drawing.strokes.last else { return }

        let points = sampledPoints(of: last)
        guard let shape = fitter.fit(points: points) else { return }   // low confidence: keep freehand

        let idealized = shape.idealizedPoints()
        guard idealized.count >= 2 else { return }

        let replacement = makeStroke(from: idealized, like: last)
        var newStrokes = drawing.strokes
        newStrokes[newStrokes.count - 1] = replacement
        let newDrawing = PKDrawing(strokes: newStrokes)

        replaceDrawing(on: canvas, with: newDrawing, undoManager: undoManager)
    }

    /// Samples a stroke's path into page-space `CGPoint`s (applying `stroke.transform`).
    private func sampledPoints(of stroke: PKStroke) -> [CGPoint] {
        let path = stroke.path
        guard path.count > 1 else {
            return path.indices.map { stroke.transform.apply(path[$0].location) }
        }
        let start = path.parametricValue(0)
        let end = path.parametricValue(CGFloat(path.count - 1))
        let interpolated = path.interpolatedPoints(in: start...end, by: .distance(sampleSpacing))
        return interpolated.map { stroke.transform.apply($0.location) }
    }

    /// Builds an idealized `PKStroke` along `points`, copying the original's ink
    /// and a representative width so the snap looks like the user's pen.
    private func makeStroke(from points: [CGPoint], like template: PKStroke) -> PKStroke {
        // Representative width from the original stroke's first control point.
        let width = template.path.first?.size.width ?? 3
        let now = Date()
        let strokePoints = points.map { pt in
            PKStrokePoint(location: pt,
                          timeOffset: 0,
                          size: CGSize(width: width, height: width),
                          opacity: 1,
                          force: 1,
                          azimuth: 0,
                          altitude: .pi / 2)
        }
        let newPath = PKStrokePath(controlPoints: strokePoints, creationDate: now)
        return PKStroke(ink: template.ink, path: newPath)
    }

    /// Applies `newDrawing`, registering one undo that restores `oldDrawing`.
    private func replaceDrawing(on canvas: PKCanvasView, with newDrawing: PKDrawing,
                                undoManager: UndoManager) {
        let oldDrawing = canvas.drawing
        let wasGroupingByEvent = undoManager.groupsByEvent
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        canvas.drawing = newDrawing
        undoManager.registerUndo(withTarget: canvas) { target in
            MainActor.assumeIsolated {
                // Re-register the inverse so redo restores the snapped version.
                let current = target.drawing
                undoManager.registerUndo(withTarget: target) { redoTarget in
                    MainActor.assumeIsolated { redoTarget.drawing = current }
                }
                target.drawing = oldDrawing
            }
        }
        undoManager.setActionName("Snap Shape")
        undoManager.endUndoGrouping()
        undoManager.groupsByEvent = wasGroupingByEvent
    }
}
```

- [ ] **Step 2: Own one `ShapeSnapController` in the controller**

Add to `NotebookViewController` a stored property near `notebookUndoManager`:

```swift
    private let shapeSnap = ShapeSnapController()
```

- [ ] **Step 3: Forward each live page's `onStrokeEnded`**

In the same place Task 25 calls `setSharedUndoManager` (the live `PageCanvasView` setup), set the page's `onStrokeEnded` to drive the snapper. `PageCanvasView` (Task 17) exposes `var onStrokeEnded: (() -> Void)?` and `let canvas`. Add, right after `pageCanvas.setSharedUndoManager(notebookUndoManager)`:

```swift
        pageCanvas.onStrokeEnded = { [weak self, weak pageCanvas] in
            guard let self, let pageCanvas else { return }
            self.shapeSnap.handleStrokeEnded(on: pageCanvas.canvas,
                                             undoManager: self.notebookUndoManager)
        }
```

- [ ] **Step 4: Fire `onStrokeEnded` from the canvas delegate**

`PageCanvasView` must call `onStrokeEnded` when the user finishes a stroke. `PKCanvasViewDelegate.canvasViewDidEndUsingTool(_:)` is the documented stroke-end signal. If Task 17 did not already wire it, add this to `PageCanvasView`'s `PKCanvasViewDelegate` conformance (Task 17 made `PageCanvasView` the canvas delegate):

```swift
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        onStrokeEnded?()
    }
```

(`canvasViewDrawingDidChange` stays as Task 17 wrote it for autosave — both delegate methods coexist.)

- [ ] **Step 5: Verify (build + run)**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
.claude/skills/run-sketchsketchsketch/run.sh sim
```
Fallback:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination "platform=iOS Simulator,name=iPad Pro 13-inch (M5)" build
```
Expected: `BUILD SUCCEEDED` and the app launches.

Acceptance checklist (open a notebook; the simulator emulates a held pen by keeping the pointer still after the drag):
1. Draw a rough rectangle, then **hold** at the end without lifting/redrawing: after ~0.45 s the wobbly outline snaps to a crisp rectangle in the same pen color/width.
2. Draw a rough circle and hold: it snaps to a clean ellipse.
3. Draw a rough straight stroke and hold: it snaps to a straight line; draw a stroke with an arrowhead and hold: it snaps to a line + arrowhead.
4. Draw a deliberately messy scribble (no recognizable shape) and hold: **nothing changes** — the freehand stroke is kept (low-confidence, never destructive).
5. After any successful snap, a single **undo** (toolbar / ⌘Z) reverts the snap back to the freehand stroke; **redo** re-applies the snapped shape (one clean undo step).
6. Drawing a new stroke quickly after the previous one (before the hold delay) does **not** snap the earlier stroke.

- [ ] **Step 6: Commit**

```bash
git add App/PageView/ShapeSnapController.swift App/PageView/NotebookViewController.swift App/PageView/PageCanvasView.swift
git commit -m "feat: hold-to-snap ShapeFitter integration with manual undo (P2-10)"
```

---

### Task 27: `PencilInteractionController` (double-tap, squeeze, barrel-roll) (P2-06)

A `UIPencilInteraction` on the canvas host honors the user's **system** Pencil settings: `preferredTapAction` for the double-tap and (iOS 17.5+) `preferredSqueezeAction` for the Pencil Pro squeeze. The controller resolves the system action and forwards it through `onDoubleTap` / `onSqueeze`; `NotebookViewController` maps those system actions to toolbar behaviors. Barrel-roll (`UITouch.rollAngle`) is feature-detected and nice-to-have.

Glue (🔧) task: UIKit interaction, verified by build + manual run on hardware (the simulator has no Pencil).

**Files:**
- Create: `App/PageView/PencilInteractionController.swift`
- Modify: `App/PageView/NotebookViewController.swift` (install the interaction; map system actions to tools)

- [ ] **Step 1: Write `PencilInteractionController`**

Create `App/PageView/PencilInteractionController.swift`:

```swift
import UIKit

/// Bridges `UIPencilInteraction` to the toolbar. Reads the user's SYSTEM
/// preferences (`preferredTapAction`, `preferredSqueezeAction`) and forwards the
/// resolved action so callers can map it to an app behavior (P2-06). Owns no
/// policy itself — `NotebookViewController` decides what each action does.
@MainActor
final class PencilInteractionController: NSObject, UIPencilInteractionDelegate {
    /// Resolved from `UIPencilInteraction.preferredTapAction` on double-tap.
    var onDoubleTap: (UIPencilPreferredAction) -> Void = { _ in }
    /// Resolved from `UIPencilInteraction.preferredSqueezeAction` (iOS 17.5+).
    var onSqueeze: (UIPencilPreferredAction) -> Void = { _ in }

    let interaction = UIPencilInteraction()

    override init() {
        super.init()
        interaction.delegate = self
    }

    /// Attaches the interaction to a view (typically the notebook host view).
    func install(on view: UIView) {
        view.addInteraction(interaction)
    }

    // MARK: - UIPencilInteractionDelegate

    /// Modern (iOS 17.5+) double-tap callback. Carries the system action directly.
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveTap tap: UIPencilInteraction.Tap) {
        onDoubleTap(UIPencilInteraction.preferredTapAction)
    }

    /// Pencil Pro squeeze (iOS 17.5+).
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        onSqueeze(UIPencilInteraction.preferredSqueezeAction)
    }

    /// Legacy double-tap callback (pre-17.5 SDKs / older hardware). Deprecated but
    /// still delivered; kept so the gesture works everywhere the app runs.
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        onDoubleTap(UIPencilInteraction.preferredTapAction)
    }
}
```

- [ ] **Step 2: Own and install the interaction**

Add to `NotebookViewController` a stored property:

```swift
    private let pencilInteraction = PencilInteractionController()
```

Install it on the view and map system actions to tools. Append to `viewDidLoad`:

```swift
        pencilInteraction.onDoubleTap = { [weak self] action in
            self?.applyPencilAction(action)
        }
        pencilInteraction.onSqueeze = { [weak self] action in
            self?.applyPencilAction(action)
        }
        pencilInteraction.install(on: view)
```

- [ ] **Step 3: Map `UIPencilPreferredAction` to toolbar behaviors**

`NotebookViewController` holds the `ToolController` (passed to `init(document:tools:)`). The previous-tool memory lets `.switchPrevious` toggle back. Append to `NotebookViewController`:

```swift
    // MARK: - Apple Pencil system actions (P2-06)

    /// Remembers the pen selected before switching to the eraser, so the system
    /// "switch to previous tool" action can return to it.
    private var previousPenSelection: ToolSelection?

    private func applyPencilAction(_ action: UIPencilPreferredAction) {
        switch action {
        case .switchEraser:
            if case .pen = tools.settings.selected {
                previousPenSelection = tools.settings.selected
            }
            tools.select(.eraser)
        case .switchPrevious:
            if case .eraser = tools.settings.selected,
               let previous = previousPenSelection {
                tools.select(previous)
            } else if case .pen = tools.settings.selected {
                // No eraser active: toggle to eraser and remember the pen.
                previousPenSelection = tools.settings.selected
                tools.select(.eraser)
            }
        case .showColorPalette, .showContextualPalette:
            onShowColorPalette?()
        case .ignore:
            break
        @unknown default:
            break
        }
        applyCurrentToolToVisibleCanvases()
    }

    /// Set by `NotebookView` to surface the toolbar's color palette/popover.
    var onShowColorPalette: (() -> Void)?
```

`applyCurrentToolToVisibleCanvases()` is the Task 22/23 helper that pushes `tools.currentTool` onto every live `PageCanvasView` via `apply(tool:)`. (If Task 22 named it differently, call that name; the contract method on each page is `PageCanvasView.apply(tool:)`.)

- [ ] **Step 4: Barrel-roll feature detection (nice-to-have)**

Barrel-roll modulates nothing required; it is feature-detected so the code is harmless on hardware without it. Add a helper to `NotebookViewController` (referenced by Task 30's touch handling if present; otherwise it documents the detection point):

```swift
    /// Apple Pencil Pro barrel-roll angle for `touch`, or `nil` if unsupported.
    /// `rollAngle` is `0` on hardware without the sensor — feature-detect by
    /// checking the touch type and a non-zero reading before using it.
    func barrelRollAngle(for touch: UITouch) -> CGFloat? {
        guard touch.type == .pencil else { return nil }
        let angle = touch.rollAngle
        return angle == 0 ? nil : angle
    }
```

- [ ] **Step 5: Verify (build + run)**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
```
Build (the simulator has no Pencil, so build is the simulator gate; behavior is verified on the device):
```bash
.claude/skills/run-sketchsketchsketch/run.sh sim
```
Fallback:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination "platform=iOS Simulator,name=iPad Pro 13-inch (M5)" build
```
Expected: `BUILD SUCCEEDED` and the app launches in the simulator.

Device run for the Pencil behaviors:
```bash
.claude/skills/run-sketchsketchsketch/run.sh device
```

Acceptance checklist (on a physical iPad with an Apple Pencil, in **Settings → Apple Pencil** set the double-tap action, then in a notebook):
1. With double-tap set to **Switch between current tool and eraser**: double-tapping the Pencil toggles the toolbar selection pen ⇄ eraser.
2. Switch double-tap to **Show Color Palette**: double-tapping surfaces the toolbar color palette/popover.
3. Switch double-tap to **Off**: double-tapping does nothing.
4. On a Pencil Pro, the **squeeze** triggers the action chosen in Settings (same mapping as double-tap).
5. The chosen action always matches the **system** preference (we never hardcode an action) — changing it in Settings changes the in-app behavior without an app relaunch.
6. (If barrel-roll is wired into stroke handling) rolling a Pencil Pro while writing has no crash/regression on hardware that lacks the sensor.

- [ ] **Step 6: Commit**

```bash
git add App/PageView/PencilInteractionController.swift App/PageView/NotebookViewController.swift
git commit -m "feat: Apple Pencil double-tap/squeeze honor system preferred actions (P2-06)"
```

---

### Task 28: Per-page template override UI + pencil-only toggle + dark-mode ink preservation (P2-12, P2-05, X-06)

Three glue concerns sharing the page chrome:
- **Per-page "change paper"** (P2-12): a page menu action calls `SketchbookDocument.setPaperOverride(_:forPageAt:)`; because paper is a background view behind the canvas, **ink is preserved by construction** — only the background swaps. The change registers undo.
- **Pencil-only toggle** (P2-05): a toolbar `Toggle` (`@Binding var pencilOnly`) flips every live canvas's `drawingPolicy` between `.pencilOnly` and `.anyInput`.
- **Dark-mode ink preservation** (X-06): PencilKit auto-darkens "default" ink; we opt that out per canvas (`overrideUserInterfaceStyle = .light` on the canvas only) so the user's chosen ink colors render exactly as picked, while the paper background still inverts for dark mode.

Glue (🔧) task: PencilKit/UIKit + document, verified by build + manual run.

**Files:**
- Create: `App/PageView/PagePaperMenu.swift`
- Modify: `App/PageView/PageCanvasView.swift` (`setDrawingPolicy`, `updatePaper`, ink-color preservation on the canvas)
- Modify: `App/PageView/NotebookViewController.swift` (change-paper action with undo; pencil-only fan-out)

- [ ] **Step 1: Preserve user ink colors in dark mode + implement the policy setter**

PencilKit darkens ink it considers "default-black" when the canvas trait is dark. Pinning the **canvas** to a light interface style stops that auto-adaptation so the exact `UIColor` the user picked is what renders; the paper view behind it keeps inverting via its own trait handling (X-06). Modify `App/PageView/PageCanvasView.swift`.

In the canvas configuration (Task 17's `init`/setup, after the canvas is created — `canvas` is the `SharedUndoCanvasView` from Task 17), add:

```swift
        // X-06: keep user-chosen ink colors exact. PencilKit only auto-darkens
        // ink when the canvas's interface style is dark; pin the (transparent)
        // canvas to light so picked colors render as-is. The paper background
        // view still adapts to dark mode independently.
        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
```

Implement (or replace) `setDrawingPolicy`:

```swift
    func setDrawingPolicy(_ policy: PKCanvasViewDrawingPolicy) {
        canvas.drawingPolicy = policy
    }
```

- [ ] **Step 2: Write the per-page paper menu builder**

Create `App/PageView/PagePaperMenu.swift`. It builds a `UIMenu` of the available templates for a page; choosing one calls back with a new `PaperSpec` (keeping the page's current size/orientation, swapping only the template). `PaperTemplate` and `PaperSpec` come from `SketchbookFormat`.

```swift
import UIKit
import SketchbookFormat

/// Builds the per-page "Change Paper" menu (P2-12). Selecting a template swaps
/// only the template on the page's current `PaperSpec` (size/orientation kept).
@MainActor
enum PagePaperMenu {
    /// Human-facing names for the selectable templates ((`.custom` is import-only,
    /// excluded from the quick menu).
    private static let selectable: [PaperTemplate] = [.blank, .ruled, .grid, .dotted]

    static func menu(current: PaperSpec,
                     choose: @escaping (PaperSpec) -> Void) -> UIMenu {
        let actions = selectable.map { template -> UIAction in
            let title = displayName(template)
            let action = UIAction(title: title,
                                  state: current.template == template ? .on : .off) { _ in
                var spec = current
                spec.template = template
                spec.customRef = nil
                choose(spec)
            }
            return action
        }
        return UIMenu(title: "Change Paper", image: UIImage(systemName: "doc.text"),
                      children: actions)
    }

    private static func displayName(_ template: PaperTemplate) -> String {
        switch template {
        case .blank: return "Blank"
        case .ruled: return "Ruled"
        case .grid: return "Grid"
        case .dotted: return "Dotted"
        case .custom: return "Custom"
        }
    }
}
```

- [ ] **Step 3: Change-paper action with undo in the controller**

`NotebookViewController` already owns `document` (a `SketchbookDocument`) and `notebookUndoManager`. The document exposes `paperSpec(forPageAt:)` and `setPaperOverride(_:forPageAt:)` (contract). Append to `NotebookViewController`:

```swift
    // MARK: - Per-page paper template (P2-12)

    /// A `UIMenu` for changing the focused page's paper. Hang this off a page-chrome
    /// "•••" button or a long-press; selecting a template swaps the background only.
    func paperMenu(forPageAt index: Int) -> UIMenu {
        let current = document.paperSpec(forPageAt: index)
        return PagePaperMenu.menu(current: current) { [weak self] newSpec in
            self?.changePaper(to: newSpec, forPageAt: index)
        }
    }

    /// Applies a new paper override and registers one undo that restores the old
    /// one. Ink is untouched — only the page's background view re-renders (§9).
    func changePaper(to newSpec: PaperSpec, forPageAt index: Int) {
        let oldSpec = document.paperSpec(forPageAt: index)
        // Per-page override is nil when it matches the notebook default.
        let newOverride: PaperSpec? = (newSpec == document.manifest.paper) ? nil : newSpec
        let oldOverride: PaperSpec? = (oldSpec == document.manifest.paper) ? nil : oldSpec

        document.setPaperOverride(newOverride, forPageAt: index)
        refreshPaperBackground(forPageAt: index)

        notebookUndoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.changePaper(to: oldOverride ?? target.document.manifest.paper,
                                   forPageAt: index)
            }
        }
        notebookUndoManager.setActionName("Change Paper")
    }

    /// Re-applies the page's paper to its live cell's `PaperBackgroundView` (Task 16)
    /// and invalidates the off-screen preview so it regenerates with the new paper.
    private func refreshPaperBackground(forPageAt index: Int) {
        let spec = document.paperSpec(forPageAt: index)
        let pageID = document.manifest.pages[index].id
        previewCache.invalidate(pageID)
        if let cell = visibleCell(forPageAt: index) {
            cell.updatePaper(spec, customImage: customImage(for: spec))
        }
    }
```

`previewCache` is the `PagePreviewCache` Task 21/22 owns; `visibleCell(forPageAt:)` is Task 22's lookup of the on-screen `PageCell`; `customImage(for:)` resolves a `.custom` template's image (Task 22's helper, mirroring `PagePlaceholderView.load`). `PageCell.updatePaper(_:customImage:)` (declared in Task 21) forwards to the live cell's `PageCanvasView`, which here gets its `updatePaper(_:customImage:)` implementation.

Add `updatePaper` to `PageCanvasView` (its background is the `private let background: PaperBackgroundView` from Task 17):

```swift
    /// Re-points the paper background; the canvas (ink) is untouched (P2-12, §9).
    func updatePaper(_ paper: PaperSpec, customImage: UIImage?) {
        background.paper = paper
        background.customImage = customImage
    }
```

(`background` is the `PaperBackgroundView` Task 17 placed behind the canvas; `PageCell.updatePaper(_:customImage:)`/`liveView` already exist on `PageCell` from Task 21.)

- [ ] **Step 4: Pencil-only toggle fan-out in the controller**

Add a property and a setter that pushes the policy to every live canvas. Append to `NotebookViewController`:

```swift
    // MARK: - Pencil-only (P2-05)

    /// When true, finger input scrolls/zooms and only the Pencil draws.
    private(set) var pencilOnly = false

    func setPencilOnly(_ enabled: Bool) {
        pencilOnly = enabled
        let policy: PKCanvasViewDrawingPolicy = enabled ? .pencilOnly : .anyInput
        for cell in collectionView.visibleCells {
            (cell as? PageCell)?.liveView?.setDrawingPolicy(policy)
        }
    }
```

Apply the current policy whenever a live canvas is (re)configured — add to the same live-cell setup in Task 22's `liveView(for:at:)` (after `setSharedUndoManager`):

```swift
        pageCanvas.setDrawingPolicy(pencilOnly ? .pencilOnly : .anyInput)
```

The pencil-only `Toggle` already lives in `ToolbarView` (Task 20's
`pencilOnlyToggle`, bound to `@Binding var pencilOnly`). `NotebookView` (Task 29)
owns the `@State var pencilOnly` that backs that binding and forwards changes to
`NotebookViewController.setPencilOnly(_:)` — i.e.
`.onChange(of: pencilOnly) { _, new in controller.setPencilOnly(new) }`. (Task 29
wires the closure; this task only provides the controller's `setPencilOnly(_:)`
fan-out and the per-canvas policy application.)

- [ ] **Step 5: Verify (build + run)**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
.claude/skills/run-sketchsketchsketch/run.sh sim
```
Fallback:
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination "platform=iOS Simulator,name=iPad Pro 13-inch (M5)" build
```
Expected: `BUILD SUCCEEDED` and the app launches; look at `/tmp/sketch-sim.png`.

Acceptance checklist (open a notebook):
1. Write some ink on a page, then use the page's **Change Paper** menu to switch ruled → grid → blank: the background template changes each time and **the ink stays exactly where it was** (nothing is erased).
2. After a paper change, a single **undo** restores the previous template (and **redo** re-applies it); ink is unaffected throughout.
3. Off-screen preview: change a page's paper, scroll it off-screen and back — the raster preview now shows the new template (cache was invalidated).
4. **Pencil-only toggle ON**: dragging a finger on the page **scrolls/zooms** and does not draw; with a Pencil (device), only the Pencil draws. Toggle **OFF**: a finger drag draws again (simulator pointer draws when off, scrolls when on).
5. **Dark mode** (Settings → Developer → Dark Appearance, or device dark mode): the paper background inverts to dark, but a stroke drawn in, e.g., red stays the **same red** — PencilKit does not auto-darken it (canvas pinned to light style).
6. Toolbar pencil-only control (Task 20's `pencilOnlyToggle`) has a VoiceOver label and reflects on/off state, and now actually flips drawing on the live canvases.

- [ ] **Step 6: Commit**

```bash
git add App/PageView/PagePaperMenu.swift App/PageView/PageCanvasView.swift App/PageView/NotebookViewController.swift
git commit -m "feat: per-page paper override (undo), pencil-only toggle, dark-mode ink preservation (P2-12, P2-05, X-06)"
```


### Task 29: `NotebookView` replaces `PagePlaceholderView`; wire `markOpened`

This is the swap that makes the canvas real: the navigation destination at
`App/Library/FolderContentView.swift:57` stops rendering the read-only
`PagePlaceholderView` and instead presents `NotebookView`, a
`UIViewControllerRepresentable` that loads the manifest via
`AppModel.store.openNotebook(id:)`, records the open via `markOpened(id:)`,
builds a `SketchbookDocument` (Task 15) over the package URL, opens it, and
hands it plus the app-global `ToolController` (Task 19) to a
`NotebookViewController` (Task 22). This is a glue task (🔧): it is verified by
a build + a manual run-app checklist; the lazy/dirty/autosave logic it relies on
is already host-tested in `SketchbookDocument`'s pure delegates
(`PageDrawingStore`, `NotebookPagesEditor`).

**Files:**
- Create: `App/PageView/NotebookView.swift`
- Modify: `App/Library/FolderContentView.swift:57`
- Delete: `App/PageView/PagePlaceholderView.swift` (replaced)

- [ ] **Step 1: Write `App/PageView/NotebookView.swift`**

`NotebookView` is async-load-then-host **and composes the on-screen chrome**: it
shows a `ProgressView` while it opens the document (UIDocument open is async), a
`ContentUnavailableView` if the open fails (spec §12: corrupt/missing notebook),
and otherwise hosts the `NotebookViewController` (via `NotebookHostView`) with the
custom `ToolbarView` mounted as a top safe-area inset and an **Add Page** control
in the navigation bar. The `ToolController` is created once per opened notebook
from `AppModel.toolSettingsURL` (added in Task 19) so pen choices persist
app-globally. The controller's `onUndoStateChanged` / `onShowColorPalette`
callbacks drive the toolbar's `canUndo`/`canRedo` and color-palette popover.
`markOpened` is best-effort (`try?`) exactly as the placeholder did — failing to
bump the recents timestamp must never block opening the notebook.

```swift
import SwiftUI
import SketchLibrary
import SketchbookFormat

/// The real page view (P2-01..P2-13): opens a `SketchbookDocument` over the
/// notebook package, builds a `NotebookViewController`, and composes the toolbar
/// + add-page chrome around it. Replaces Phase 1's read-only `PagePlaceholderView`.
struct NotebookView: View {
    @Environment(AppModel.self) private var model
    let notebookID: UUID

    @State private var vc: NotebookViewController?
    @State private var tools: ToolController?
    @State private var pencilOnly = false
    @State private var canUndo = false
    @State private var canRedo = false
    @State private var showColorPalette = false
    @State private var loadError = false

    var body: some View {
        Group {
            if let vc, let tools {
                NotebookHostView(controller: vc)
                    .ignoresSafeArea()
                    .safeAreaInset(edge: .top) {
                        ToolbarView(tools: tools, canUndo: canUndo, canRedo: canRedo,
                                    onUndo: { vc.performUndo() }, onRedo: { vc.performRedo() },
                                    pencilOnly: $pencilOnly, showColorPalette: $showColorPalette)
                    }
                    .onChange(of: pencilOnly) { _, on in vc.setPencilOnly(on) }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { vc.addPageAtEnd() } label: { Image(systemName: "plus.square.on.square") }
                                .accessibilityIdentifier("addPageButton")
                                .accessibilityLabel("Add Page")
                        }
                    }
            } else if loadError {
                ContentUnavailableView("Can't open this notebook", systemImage: "exclamationmark.triangle",
                                       description: Text("The notebook may be damaged or was created by a newer version of the app."))
            } else { ProgressView() }
        }
        .task { await load() }
    }

    @MainActor private func load() async {
        do {
            let opened = try await model.store.openNotebook(id: notebookID)
            let doc = SketchbookDocument(fileURL: opened.packageURL, manifest: opened.manifest)
            let didOpen = await doc.open()
            guard didOpen else { loadError = true; return }
            let tc = ToolController(settingsURL: model.toolSettingsURL)
            let controller = NotebookViewController(document: doc, tools: tc)
            controller.onUndoStateChanged = { u, r in canUndo = u; canRedo = r }
            controller.onShowColorPalette = { showColorPalette = true }
            self.tools = tc
            self.vc = controller
            try? await model.store.markOpened(id: notebookID)
        } catch { loadError = true }
    }
}

/// Thin `UIViewControllerRepresentable` over `NotebookViewController`. Kept
/// separate from `NotebookView` so the async open lives in SwiftUI `.task` and
/// the representable only ever receives an already-built controller.
struct NotebookHostView: UIViewControllerRepresentable {
    let controller: NotebookViewController

    func makeUIViewController(context: Context) -> NotebookViewController { controller }

    func updateUIViewController(_ controller: NotebookViewController, context: Context) {
        // The controller is owned by SwiftUI @State for the lifetime of the view;
        // nothing to push on update.
    }
}
```

The controller members this composition relies on are defined across the glue
tasks: `performUndo()` / `performRedo()` / `refreshUndoToolbarState()` /
`onUndoStateChanged` (Task 25), `setPencilOnly(_:)` (Task 28), `addPageAtEnd()`
(Task 24), and `onShowColorPalette` (Task 27). The contract block lists them all.

- [ ] **Step 2: Swap the navigation destination at `App/Library/FolderContentView.swift:57`**

Replace the single `PagePlaceholderView` line. Everything else in the file is
unchanged.

```swift
        .navigationDestination(for: NotebookInfo.self) { notebook in
            NotebookView(notebookID: notebook.id)
        }
```

- [ ] **Step 3: Delete the obsolete placeholder**

```bash
git rm App/PageView/PagePlaceholderView.swift
```

`PagePlaceholderView` was the only reference to itself; `PaperCanvasView`
(its background renderer) is still used by the new-notebook preview and is
untouched.

- [ ] **Step 4: Verify — regenerate, build, run**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
.claude/skills/run-sketchsketchsketch/run.sh sim
```

Fallback build (if not using the skill):
```bash
xcodebuild -scheme SketchSketchSketch \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build
```
Expected: `BUILD SUCCEEDED`.

Acceptance checklist (observe in the running app + the `/tmp/sketch-sim.png`
screenshot):
1. The library grid still loads (sidebar: All Notebooks / Recents / Favorites / Trash).
2. Tapping a notebook cell pushes a page view that shows the **paper template
   behind a writable canvas** (not the old read-only scroll view), with the
   custom toolbar docked.
3. The pushed view's title is the notebook title, inline.
4. Tapping a notebook with a custom/PDF template still renders that paper behind
   the canvas (per-page background comes from `PaperBackgroundView`, Task 16).
5. Going **back** to the library, then opening the same notebook again, shows the
   same first page (the document re-opens cleanly).
6. The notebook now appears at the top of **Recents** after opening it (proves
   `markOpened` fired through the new path).
7. Opening a notebook whose package was deleted out from under the app shows the
   "Can't open this notebook" `ContentUnavailableView`, not a crash.

- [ ] **Step 5: Commit**

```bash
git add App
git commit -m "feat: NotebookView hosts SketchbookDocument; replace placeholder; wire markOpened (P2-01)"
```

---

### Task 30: Autosave end-to-end + Scribble verification

The pieces exist (the `SketchbookDocument` marks pages dirty on
`setDrawingData`; `PageCanvasView.onDrawingChanged` fires on
`canvasViewDrawingDidChange`; `NotebookViewController` owns both). This task
wires them into one continuous, debounced, never-lose-a-stroke loop and proves it
end-to-end: a stroke flows canvas → debounce → `document.setDrawingData` →
`updateChangeCount(.done)` → UIDocument autosave, and a **forced** save fires on
backgrounding and on close (X-10 — no Save button). It also verifies P2-11
Scribble in the existing text fields (rename/search), which is system behavior we
only confirm rather than implement. This is a glue task (🔧); the dirty/lazy save
correctness is host-tested in the pure stores, and the debounce/force-save wiring
is verified by the run-app checklist below and the Task 32 reopen-shows-ink UI
test.

**Files:**
- Modify: `App/PageView/NotebookViewController.swift` (autosave wiring)
- Modify: `App/PageView/PageCell.swift` (`flushIfDirty` on recycle)

- [ ] **Step 1: Add the debounced autosave coordinator to `NotebookViewController`**

Add a private `AutosaveCoordinator` to `NotebookViewController.swift` and route
every live page's `onDrawingChanged` through it. The coordinator coalesces rapid
stroke changes per page (so we never write on every `pointsAdded` callback) and
exposes `flushAll()` for the force-save paths. Insert this nested type and the
property/wiring inside the existing `NotebookViewController` (it already holds
`document` and builds `PageCanvasView`s in Task 22).

```swift
// MARK: - Autosave (X-10)

extension NotebookViewController {
    /// Debounces per-page drawing changes before they reach the document, then
    /// lets UIDocument's own autosave persist them. Coalesces a burst of
    /// `canvasViewDrawingDidChange` callbacks into one `setDrawingData` per page.
    @MainActor
    final class AutosaveCoordinator {
        private unowned let document: SketchbookDocument
        private var pending: [UUID: Data] = [:]
        private var timer: Timer?
        private let interval: TimeInterval

        init(document: SketchbookDocument, interval: TimeInterval = 0.75) {
            self.document = document
            self.interval = interval
        }

        /// Records the latest drawing bytes for a page and (re)arms the debounce.
        func record(_ data: Data, for pageID: UUID) {
            pending[pageID] = data
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: interval,
                                         repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushAll() }
            }
        }

        /// Pushes every pending page into the document synchronously. Safe to call
        /// from `record`, on background, and on close. UIDocument's autosave (or
        /// our forced `document.save`) then writes only the dirty pages.
        func flushAll() {
            timer?.invalidate()
            timer = nil
            guard !pending.isEmpty else { return }
            let snapshot = pending
            pending.removeAll()
            for (pageID, data) in snapshot {
                document.setDrawingData(data, for: pageID)
            }
        }
    }
}
```

Add the property and create it once the document is set (in `init`/`viewDidLoad`,
next to where Task 22 stores `document` and `tools`):

```swift
    private lazy var autosave = AutosaveCoordinator(document: document)
```

When `NotebookViewController` makes a live `PageCanvasView` for `pageID`
(Task 22's `liveView(for:at:)`), set its change callback to feed the
coordinator instead of touching the document directly — replace the
`pageCanvas.onDrawingChanged = ...` assignment from Task 22 with:

```swift
        pageCanvas.onDrawingChanged = { [weak self] data in
            self?.autosave.record(data, for: pageID)
        }
```

- [ ] **Step 2: Force-save on background and on disappear (X-10)**

Add lifecycle observers to `NotebookViewController` so a stroke can never be lost
by app suspension or by navigating back. `flushAll()` drains the debounce into the
document; `document.save(to:for:)` (or `autosave` settling) then persists. On
close we also `document.close()` to release the file coordinator (spec §10).

```swift
// MARK: - Force-save lifecycle (X-10)

extension NotebookViewController {
    /// Call from `viewDidLoad` (Task 22) to start observing backgrounding.
    func installAutosaveLifecycle() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleWillResignActive),
            name: UIApplication.willResignActiveNotification, object: nil)
    }

    @objc private func handleWillResignActive() {
        autosave.flushAll()
        document.save(to: document.fileURL, for: .forSaving) { _ in }
    }

    /// The notebook is leaving the screen (back-navigation / dismissal): flush,
    /// save, and close the document so the package's file coordination is
    /// released for the next opener.
    func flushAndClose() {
        autosave.flushAll()
        document.close { _ in }
    }
}
```

Hook `installAutosaveLifecycle()` into the existing `viewDidLoad` (one line, next
to the collection-view setup) and call `flushAndClose()` from
`viewDidDisappear(_:)` when `isMovingFromParent || isBeingDismissed`:

```swift
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || isBeingDismissed {
            flushAndClose()
        }
    }
```

- [ ] **Step 3: Flush a dirty live page when its cell is recycled**

When the collection recycles a `PageCell` that currently hosts a live
`PageCanvasView` (scrolled off-screen), its latest ink must reach the document
before the cell is reused for another page. `PageCell.flushIfDirty()` (Task 21)
already exists as the hook and already invokes `onFlush?(pageID, data)` with the
live canvas's current bytes; `onFlush: ((UUID, Data) -> Void)?` and `livePageID`
are declared in Task 21. This task only changes **what** the closure does: route
the flush through the autosave coordinator. In `NotebookViewController`'s
`liveView(for:at:)` / `cellForItemAt` path (Task 22), set the cell's flush
closure to record into `autosave` (replacing the Task 22 `cell.onFlush`
assignment):

```swift
        cell.onFlush = { [weak self] pageID, data in
            self?.autosave.record(data, for: pageID)
        }
```

(`flushIfDirty()`, `liveView`, `livePageID`, and the `onFlush` type all live in
`PageCell` from Task 21 — no `PageCell` re-declaration is needed here.)

- [ ] **Step 4: Verify — regenerate, build, run, exercise autosave + Scribble**

```bash
cd /Users/davidneto/sketchsketchsketch && xcodegen generate
.claude/skills/run-sketchsketchsketch/run.sh sim
```
Expected: `BUILD SUCCEEDED`, app launches.

Autosave acceptance checklist (run the app; the simulator can draw with the
mouse/trackpad as a finger when `drawingPolicy` is `.anyInput`, or use a
connected iPad via `run.sh device` for Pencil):
1. Open a notebook, draw several strokes, wait ~1 second (the debounce), then
   **navigate back** to the library and reopen the notebook — the strokes are
   still there (proves debounce → `setDrawingData` → autosave → reopen).
2. Draw, then immediately background the app (Home / swipe up) **before** the
   debounce would fire; relaunch and reopen — the strokes survive (proves the
   `willResignActive` force-save path).
3. Draw on page 1, scroll far down so page 1's cell recycles into a preview, then
   scroll back up — page 1 still shows the ink (proves `flushIfDirty` on recycle).
4. No "Save" button exists anywhere; saving is invisible (X-10).

Scribble acceptance checklist (P2-11 — system behavior, verify only):
5. In the library, open the **New Notebook** sheet and, on a Scribble-capable
   device/Pencil, handwrite into the title field — text is transcribed.
6. Use the **search** field (`.searchable`) and the **rename** alert text field —
   Scribble transcribes into both. (These are stock `UITextField`s; no app code
   gates Scribble, so this is a confirmation, not an implementation.)

- [ ] **Step 5: Commit**

```bash
git add App
git commit -m "feat: end-to-end debounced autosave + force-save on background/close; verify Scribble (X-10, P2-11)"
```

---

### Task 31: Performance — 200-page lazy-open budget (P2-13)

P2-13's load-bearing claim is that opening a 200-page notebook reads only the
manifest and the first page's drawing — so the first page appears in well under a
second regardless of notebook length. This task proves it two ways. (a) ✅ A
**host** test in `SketchbookFormat` generates a synthetic 200-page package (a
manifest with 200 `PageEntry`s plus 200 empty `pages/<id>.drawing` files), then
asserts that the lazy open path — manifest decode plus a single
`PageDrawingStore.drawingData(for:)` on the first page — completes within a
generous budget and that it touched **only** the first page file (the other 199
remain untouched, verified by access bookkeeping, not by wall-clock alone).
(b) 🔧 A UI/launch metric reuses the existing `XCTApplicationLaunchMetric` plus a
note to manually open the generated notebook and confirm the first page renders
immediately.

**Files:**
- Create: `Packages/SketchbookFormat/Tests/SketchbookFormatTests/LazyOpenPerformanceTests.swift`
- (UI metric reuses `UITests/SketchUITests.swift:testLaunchPerformance` — no change)

- [ ] **Step 1: Write the failing host performance test**

The test builds the package on disk by hand (no UIDocument — pure Foundation +
`SketchbookPackage` path helpers), then measures the lazy-open work and asserts
the touched-file set. "Touched only the first page" is proven by deleting the
other 199 drawing files *after* generation but *before* the lazy open and showing
the open still succeeds — i.e. the open never needs them. This is a stronger,
deterministic assertion than a timer alone, and it directly encodes the P2-13
contract: only manifest + first page are read on open.

```swift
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
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd Packages/SketchbookFormat && swift test --filter LazyOpenPerformanceTests
```
Expected: build fails / tests fail because `PageDrawingStore` (Task 13) is the
only new dependency — if Tasks 13–14 are already merged this compiles and passes
immediately, so the meaningful red is when this file is added before those land.
Expected failure output names the missing symbol, e.g.:
```
error: cannot find 'PageDrawingStore' in scope
```
(If Tasks 13–14 are already in place, this test is green on first run — that is
the intended end state; the file still must exist and be committed as the P2-13
regression guard.)

- [ ] **Step 3: Confirm the lazy-open contract holds (no production change needed)**

No new production code is required: `SketchbookPackage.open` already reads only
`manifest.json`, and `PageDrawingStore.drawingData(for:)` (Task 13) reads exactly
one page file. This task's deliverable is the **regression test** that locks the
behavior. If the test fails because some earlier code eagerly enumerated
`pages/`, fix that code so open touches only the manifest + requested page — but
per Tasks 13/15's design it does not.

- [ ] **Step 4: Run, expect PASS**

```bash
cd Packages/SketchbookFormat && swift test --filter LazyOpenPerformanceTests
```
Expected:
```
Test Suite 'LazyOpenPerformanceTests' passed
     Executed 2 tests, with 0 failures
```

- [ ] **Step 5: Confirm the UI/launch metric still measures (no code change)**

The on-device proxy is the existing `testLaunchPerformance` in
`UITests/SketchUITests.swift` (`XCTApplicationLaunchMetric`). Run it and note the
metric; first-page render after opening the generated 200-page notebook should be
visually immediate.

```bash
.claude/skills/run-sketchsketchsketch/run.sh test-sim
```
Expected: `testLaunchPerformance` records a launch metric (well under 2 s on the
simulator; formal hardware budget for P2-13/X-02 is asserted from the metric log).

- [ ] **Step 6: Commit**

```bash
git add Packages/SketchbookFormat
git commit -m "test: 200-page lazy-open touches only manifest+first page within budget (P2-13)"
```

---

### Task 32: UI critical-path test

The Phase 2 critical path (spec §13): open a notebook → draw with the pens →
switch pens → erase → add a page → undo/redo → reopen and confirm ink persisted.
This extends `UITests/SketchUITests.swift` (the same file Phase 1's Task 18
authored) with a second test that drives the real canvas through accessibility
identifiers the toolbar and notebook chrome already expose (Tasks 20/24/25). It
is a glue task (🔧): XCUITest against the simulator. Because XCUITest cannot
synthesize true Pencil pressure, it draws by dragging on the canvas in
`.anyInput` mode and asserts persistence by reopening the notebook and checking
that the canvas reports non-empty ink via a `pageHasInk` accessibility value the
canvas publishes.

**Files:**
- Modify: `UITests/SketchUITests.swift`
- Modify: `App/PageView/ToolbarView.swift` (accessibility identifiers, if not already present)
- Modify: `App/PageView/PageCanvasView.swift` (publish an `ink-present` accessibility value)

- [ ] **Step 1: Ensure the canvas publishes whether it has ink (for assertion)**

XCUITest can't read `PKDrawing` directly, so the canvas exposes a queryable
accessibility value. In `App/PageView/PageCanvasView.swift`, after a drawing
change, set the canvas's accessibility identifier/value so the test can assert
"this page has ink". Add inside `PageCanvasView` (it already forwards
`canvasViewDrawingDidChange` to `onDrawingChanged`):

```swift
    /// Mirrors whether the page currently has any strokes, so UI tests can
    /// assert persistence without reading PencilKit internals.
    func publishInkAccessibility() {
        canvas.isAccessibilityElement = true
        canvas.accessibilityIdentifier = "pageCanvas"
        canvas.accessibilityValue = canvas.drawing.strokes.isEmpty ? "empty" : "hasInk"
    }
```

Call `publishInkAccessibility()` at the end of `configure(...)` and from the
drawing-changed handler (next to `onDrawingChanged?(...)`), so the value tracks
live edits and the loaded-from-disk state.

- [ ] **Step 2: Confirm the toolbar exposes stable identifiers**

The test taps tools by accessibility identifier. `ToolbarView` (Task 20) and the
notebook chrome (Task 24/25) must expose these (add `.accessibilityIdentifier`
where missing):

- `tool-fountain`, `tool-ballpoint`, `tool-pencil`, `tool-highlighter`
- `tool-eraser`
- `undoButton`, `redoButton`
- `addPageButton`

```swift
// In ToolbarView buttons, e.g. the fountain pen button:
//     .accessibilityIdentifier("tool-fountain")
// the eraser button:
//     .accessibilityIdentifier("tool-eraser")
// undo / redo:
//     .accessibilityIdentifier("undoButton") / "redoButton"
// In NotebookViewController's add-page control:
//     addPageBarButton.accessibilityIdentifier = "addPageButton"
```

- [ ] **Step 3: Write the critical-path UI test**

Append a second test method to `UITests/SketchUITests.swift` (keep the existing
`testCriticalPath_createRenameFavoriteTagDeleteRestore` and
`testLaunchPerformance`). It creates a fresh notebook (so the run is
self-contained), opens it, draws, switches tools, erases, adds a page, undoes and
redoes, then navigates back and reopens to confirm ink persisted.

```swift
    func testCriticalPath_drawSwitchPensEraseAddPageUndoRedoReopen() {
        let app = XCUIApplication()
        app.launch()

        // Create a fresh notebook to draw in.
        app.buttons["addMenu"].tap()
        let newNotebookButton = app.buttons
            .matching(NSPredicate(format: "label == 'New Notebook'")).firstMatch
        XCTAssertTrue(newNotebookButton.waitForExistence(timeout: 5))
        newNotebookButton.tap()
        let titleField = app.textFields["notebookTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("Draw Book")
        app.buttons["createNotebookButton"].tap()

        // Open it.
        let cell = app.staticTexts["Draw Book"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()

        // The page canvas is on screen.
        let canvas = app.otherElements["pageCanvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // Helper: drag a short stroke across the canvas.
        func draw() {
            let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.35))
            let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
            start.press(forDuration: 0.05, thenDragTo: end)
        }

        // Draw with each of the four pens.
        app.buttons["tool-fountain"].tap();    draw()
        app.buttons["tool-ballpoint"].tap();   draw()
        app.buttons["tool-pencil"].tap();      draw()
        app.buttons["tool-highlighter"].tap(); draw()

        // Ink is present.
        XCTAssertEqual(canvas.value as? String, "hasInk")

        // Switch to the eraser and erase across the strokes.
        app.buttons["tool-eraser"].tap()
        let eraseStart = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
        let eraseEnd = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.35))
        eraseStart.press(forDuration: 0.05, thenDragTo: eraseEnd)

        // Add a page.
        let addPage = app.buttons["addPageButton"]
        XCTAssertTrue(addPage.waitForExistence(timeout: 5))
        addPage.tap()

        // Undo several steps, then redo, exercising the notebook-level manager.
        let undo = app.buttons["undoButton"]
        let redo = app.buttons["redoButton"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap(); undo.tap()
        redo.tap()

        // Re-select a pen and draw once more so we have guaranteed persisted ink.
        app.buttons["tool-fountain"].tap()
        draw()
        XCTAssertEqual(canvas.value as? String, "hasInk")

        // Navigate back to the library (force-save on disappear) and reopen.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let reopen = app.staticTexts["Draw Book"].firstMatch
        XCTAssertTrue(reopen.waitForExistence(timeout: 5))
        reopen.tap()

        // The first page still has ink after a full close/open round-trip.
        let reopenedCanvas = app.otherElements["pageCanvas"].firstMatch
        XCTAssertTrue(reopenedCanvas.waitForExistence(timeout: 5))
        XCTAssertEqual(reopenedCanvas.value as? String, "hasInk")
    }
```

- [ ] **Step 4: Run the UI tests, expect PASS**

```bash
.claude/skills/run-sketchsketchsketch/run.sh test-sim
```
(The driver erases the simulator first, so "Draw Book" never collides with a
prior run. Fallback:
`xcodebuild -scheme SketchSketchSketch -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' test`
after `xcrun simctl erase` if a stale "Draw Book" exists.)

Expected: all three UI tests pass —
`testCriticalPath_createRenameFavoriteTagDeleteRestore`,
`testCriticalPath_drawSwitchPensEraseAddPageUndoRedoReopen`, and
`testLaunchPerformance`. UI tests are timing-sensitive: if a tool-button query
fails, add/confirm the `.accessibilityIdentifier` on that control rather than
sleeping; if the drag registers no ink, confirm the canvas `drawingPolicy` is
`.anyInput` in the test build (Task 17/28) so a simulator finger-drag draws.

- [ ] **Step 5: Commit**

```bash
git add App UITests
git commit -m "test: UI critical path - draw/switch pens/erase/add page/undo-redo/reopen shows ink (P2-01..P2-13)"
```


