# Phase 2 — Handwriting Core: Design

**Status:** Approved design. Implements BIBLE.md requirements P2-01–P2-13 under
cross-cutting requirements X-01–X-13.
**Date:** 2026-06-13
**Builds on:** `docs/specs/2026-06-12-phase-1-foundation-library-design.md`
(the `.sketchbook` format, `LibraryStore`, the page-view placeholder this phase replaces).

Phase 2 is "the reason the app exists" (BIBLE §5) and gets the most polish
budget. It replaces the read-only `PagePlaceholderView` with a real PencilKit
writing surface, plus the tools, page management, and incremental persistence
that make the app usable as a notebook.

## Decisions Made During Brainstorm

| Decision | Choice |
|----------|--------|
| Page navigation | **Hybrid**: continuous vertical scroll, but page-aware — snap-to-page, live page indicator, thumbnail scrubber. |
| Canvas architecture | **Virtualized vertical collection** of page cells: visible pages are live `PKCanvasView`s; off-screen pages are cached raster previews. **Page-scoped zoom** (each page canvas owns its own zoom). |
| Tool UI | **Custom toolbar** driving PencilKit tools directly. No `PKToolPicker`. |
| Shape assistance (P2-10) | **Full custom `ShapeFitter`** (line, arrow, rectangle, ellipse, triangle), triggered by hold-to-snap at stroke end. |
| Persistence | **`SketchbookDocument: UIDocument`** with **lazy per-page loading** and debounced per-page autosave. |
| Tool-settings scope | **App-global** (a user's pens follow them across notebooks), not per-notebook. |
| Undo | **One notebook-level `UndoManager`** in the responder chain; programmatic edits register undo manually. |
| Lasso selection | **Out of scope** — that is `P3-05` (Phase 3). The toolbar reserves space for it. |

## Verified API Foundations

These facts were verified against Apple's documentation (developer.apple.com) on
2026-06-13. Implementers should not re-derive them. Minimum-version notes are
informational only — the app targets iPadOS 18, where all of these are available.

| Area | Verified fact | API symbols |
|------|---------------|-------------|
| Pen styles (P2-02) | Native ink types exist; set `canvasView.tool` directly (no `PKToolPicker`). Mapping: Fountain→`.fountainPen`, Ballpoint→`.pen`, Pencil→`.pencil`, Highlighter→`.marker` (translucent color). `.fountainPen` et al. are iOS 17+. | `PKInkingTool(ink:color:width:)`, `PKInkingTool.InkType`, `PKCanvasView.tool` |
| Eraser (P2-04) | Whole-stroke **and** pixel erasers are both native; width settable (iOS 16.4+). | `PKEraserTool`, `.EraserType.vector`, `.EraserType.bitmap`, `init(_:width:)` |
| Zoom (P2-08) | `PKCanvasView` **is a `UIScrollView`** → built-in pinch zoom; inking while zoomed works (strokes captured in content coordinates). **Must zoom the canvas itself** — nesting it as a scaled subview blurs ink. Practical max ~10×. | `minimumZoomScale`, `maximumZoomScale`, `zoomScale` |
| Pencil-only (P2-05) | `drawingPolicy = .pencilOnly` → finger scrolls/zooms, Pencil draws; `.anyInput` → finger also draws. Palm rejection is automatic/system. `allowsFingerDrawing` is deprecated. | `PKCanvasView.drawingPolicy`, `PKCanvasViewDrawingPolicy` |
| Pencil gestures (P2-06) | Honor system double-tap via `preferredTapAction`; Pencil Pro squeeze via `preferredSqueezeAction` + `didReceiveSqueeze` (iOS 17.5+); barrel-roll via `UITouch.rollAngle` (0 when unsupported — feature-detect). | `UIPencilInteraction`, `UIPencilPreferredAction`, `UITouch.rollAngle` |
| Persistence (P2-13) | `PKDrawing` round-trips through `Data`; a delegate callback fires on change; a drawing renders to a `UIImage` for previews/thumbnails. | `PKDrawing.dataRepresentation()`, `init(data:) throws`, `canvasViewDrawingDidChange(_:)`, `PKDrawing.image(from:scale:)`, `PKDrawing.bounds` |
| Shapes (P2-10) | **No public shape-recognition/snap API exists** (adversarially confirmed). Stroke geometry is exposed, so a custom fitter is feasible. | `PKStroke.path`, `PKStrokePath.interpolatedPoints(in:by:)`, `PKStrokePoint.location` |
| Undo (P2-09) | `PKCanvasView` has no public undo API; it auto-registers **interactive** strokes against the responder-chain `UndoManager`. **Programmatic** `drawing.strokes` edits do **not** register and can corrupt the manager (FB7794075) — wrap them in manual `registerUndo` inside an undo group. | `UIResponder.undoManager`, `UndoManager.registerUndo(withTarget:handler:)`, `groupsByEvent` |

Two facts above are load-bearing and shape the architecture:
1. **Zoom must live on the page canvas, not an outer scroll view** → confirms the
   page-scoped-zoom model (the outer collection scrolls between pages; it never zooms).
2. **Programmatic stroke edits break undo unless registered manually** → the
   `ShapeFitter` (and any future lasso/object edit) must register its own undo.

## 1. Architecture / Module Structure

Follows Phase 1's split — pure, host-testable logic in SPM packages; PencilKit /
UIKit glue in the app target.

| Unit | Purpose | Depends on |
|------|---------|------------|
| `SketchCanvas` (new local SPM pkg, pure Swift / CoreGraphics) | `ShapeFitter` (point arrays → fitted primitive), `ToolModel` (pen styles, per-tool color/width, `Codable` persistence + defaults), geometry helpers. No PencilKit-UI dependency, so it runs under `swift test` on the host Mac. | Foundation, CoreGraphics |
| `SketchbookFormat` (existing pkg) | Add `SketchbookDocument: UIDocument` (lazy per-page IO, dirty tracking, autosave) and per-page drawing read/write helpers. Manifest gains no breaking change (see §10). | Foundation, UIKit |
| App target (SwiftUI + PencilKit) | `PageCanvasView` (`UIViewRepresentable` over `PKCanvasView`), the virtualized notebook collection + controller, the SwiftUI custom toolbar, Pencil interactions, undo coordination, autosave wiring, thumbnail scrubber. | both packages, PencilKit |

**Why `ShapeFitter` is isolated:** it is the riskiest, most algorithmic code in
the phase. Keeping it pure makes it golden-testable without a simulator, mirroring
how Phase 1 isolated format/index logic.

## 2. The Page Canvas (P2-01, P2-05, P2-08)

`PageCanvasView` is a `UIViewRepresentable` (SwiftUI host) around a `PKCanvasView`,
with the **existing `PaperCanvasView` rendered behind it** (the canvas is
transparent). Consequences that fall out for free:

- Per-page paper template (P2-12) and dark-mode paper inversion (X-06) reuse
  Phase 1 rendering; changing a page's template only swaps the background view.
- Pressure and tilt response (P2-01) are native to PencilKit.
- **Pencil-only mode** (P2-05) is a single property: `.pencilOnly` ⇄ `.anyInput`.
  Palm rejection is automatic.
- **Zoom** (P2-08) uses the canvas's own scroll view: `minimumZoomScale = 1`,
  `maximumZoomScale ≈ 6`. Writing while zoomed works because strokes are captured
  in content coordinates. Never wrap-and-scale the canvas.

## 3. Notebook Container & Navigation (Hybrid; P2-07, P2-08, P2-13)

A **virtualized vertical `UICollectionView`** (one cell per page) hosted in the app:

- **Cell recycling by visibility:** on-screen pages get a live `PageCanvasView`
  (interactive); off-screen pages get a lightweight `UIImageView` showing a cached
  raster preview (`PKDrawing.image(from:bounds:scale:)`, regenerated/cached in an
  in-memory LRU). Recycling a cell flushes its page if dirty (§10) before reuse.
- **Lazy IO** (P2-13): opening a notebook reads only the manifest and the first
  page's `.drawing`; other pages' drawing data load as they scroll into range.
  This is what makes a 200-page notebook show its first page in <1 s.
- **Page-scoped zoom:** pinch on the focused page zooms that page's canvas. While
  `zoomScale > 1`, the outer collection's scrolling is disabled (the canvas's own
  scroll view handles panning within the zoomed page); pinch back to 1× re-enables
  vertical scroll. Gesture coordination lives in the collection controller.
- **Page operations** (P2-07): add at end, insert between (at a given index),
  delete (with undo). "**Infinite next page**" auto-appends a blank page when the
  user writes near the bottom of the last page (a setting; default on).
- **Fast navigation** (P2-07): a thumbnail scrubber / sidebar of page previews plus
  a live "page n of N" indicator. Tapping a thumbnail scrolls to that page.

## 4. Tool Model & Custom Toolbar (P2-02, P2-03)

`ToolModel` (in `SketchCanvas`):

- `enum PenStyle { fountain, ballpoint, pencil, highlighter }` → maps to the native
  ink types in the table above. Highlighter uses `.marker` with a translucent color.
- Each pen stores its own `color` (a codable color) and `width`. The eraser stores
  its mode (`vector` | `pixel`) and width.
- A `ToolSettings` value (Codable) holds all per-tool state plus the
  last-selected tool. **Persisted app-globally** in Application Support
  (`tools.json`), so preferences follow the user across notebooks (P2-03).

Toolbar (SwiftUI, docked): undo / redo · the four named pens · eraser · color
swatches + full color picker (`ColorPicker`) · width control. Tapping the
already-selected tool reopens its settings popover. Selecting a tool sets
`canvasView.tool = PKInkingTool(ink:color:width:)` (or `PKEraserTool`). VoiceOver
labels and Dynamic Type on every control (X-07).

## 5. Eraser (P2-04)

`PKEraserTool` with a UI toggle between **stroke (`.vector`)** and **pixel
(`.bitmap`)** modes, plus an eraser width. Switching to the eraser does not lose
the previously selected pen (tap-again or double-tap returns to it).

## 6. Shape Assistance Engine — `ShapeFitter` (P2-10)

No public PencilKit API does this, so it is fully custom and lives in `SketchCanvas`:

- **Trigger:** hold-to-snap. When a stroke ends and the pencil dwells/holds briefly
  (detected via `canvasViewDidEndUsingTool` + a hold timer), the just-drawn stroke
  is a candidate.
- **Input:** the candidate's points, sampled via `PKStroke.path` /
  `interpolatedPoints(in:by:)` → `[CGPoint]`.
- **Classification (pure):** fit and score **straight line, arrow, rectangle,
  ellipse, triangle**; pick the best fit above a confidence threshold (closed-ness,
  corner detection, residuals). Returns an idealized geometry or `nil`.
- **Replacement:** if a shape is recognized, replace the freehand `PKStroke` with a
  synthesized idealized stroke (same ink/color/width) in `drawing.strokes`. Because
  this is a programmatic edit, it is wrapped in **manual undo registration**
  (`groupsByEvent = false` → mutate → `registerUndo` inside `begin/endUndoGrouping`
  → restore) so a single undo reverts the snap (FB7794075 mitigation).

Classification is golden-tested with recorded point sets; rendering/replacement is
verified in UI tests.

## 7. Undo / Redo (P2-09)

A **single notebook-level `UndoManager`** is installed in the responder chain above
all page canvases (e.g. on the hosting view controller), so interactive strokes
across pages share one deep history. Programmatic mutations register undo manually:
shape snap (§6), page add/insert/delete (§3), and per-page template change (§9).
Wired to the system three-finger gestures, ⌘Z / ⇧⌘Z keyboard shortcuts, and the
toolbar buttons (X-13, P2-09).

## 8. Apple Pencil Interactions (P2-06)

A `UIPencilInteraction` on the canvas host honors the user's **system** settings:
`preferredTapAction` for double-tap and `preferredSqueezeAction` +
`pencilInteraction(_:didReceiveSqueeze:)` for Pencil Pro squeeze (iOS 17.5+). System
actions map to toolbar behaviors (switch eraser / switch to previous tool / show
color palette / show contextual palette). Barrel-roll (`UITouch.rollAngle`) may
modulate fountain-pen width where the hardware supports it — feature-detected,
nice-to-have, never required.

## 9. Per-Page Template Override (P2-12)

Already modeled in Phase 1 (`NotebookManifest.PageEntry.paperOverride`). Because the
paper is a background view behind the canvas, changing a page's template swaps only
that background — **ink is preserved by construction**. UI: a per-page "change
paper" action (from the page menu / thumbnail). The change registers undo.

## 10. Persistence & Autosave (P2-13, X-10, X-11)

Introduce **`SketchbookDocument: UIDocument`** — the `UIDocument` that Phase 1
deliberately deferred to "arrive with the Phase 2 canvas." It manages the
`.sketchbook` package as a directory `FileWrapper`:

- **Open (lazy):** parse `manifest.json` and read only the first page's `.drawing`
  eagerly; hold child wrappers for other pages and read their bytes on demand.
- **Edit tracking:** each page canvas reports changes via
  `canvasViewDrawingDidChange`; the document marks that page dirty and calls
  `updateChangeCount(.done)`, which drives UIDocument's debounced autosave.
- **Save (incremental):** write a directory wrapper that **reuses unchanged child
  wrappers and replaces only dirty pages'** `.drawing` files atomically, and update
  `manifest.modifiedAt`. Force a save on backgrounding and on close (X-10 — no Save
  button; never lose a stroke).
- **Coordination:** UIDocument uses `NSFileCoordinator`, which is exactly what
  Phase 8 (iCloud) will need — no rework later.
- **Format/versioning (X-11):** no breaking manifest change in Phase 2.
  `manifest.formatVersion` stays `1`. PKDrawing data is self-describing/back-compat
  on decode; the iOS-17 "version 2" inks need no manifest gate at the iPadOS-18
  target. (If a future need arises, add a `contentVersion` field then.)
- Page raster previews/thumbnails remain a **regenerable cache** (in-memory LRU;
  the existing cover/first-page thumbnail stays under Caches/) — never written
  inside the package.

## 11. Cross-Cutting

| Requirement | Approach |
|-------------|----------|
| X-03 ink latency / 120 Hz | Nothing is layered over `PKCanvasView`; the low-latency pipeline and ProMotion 120 Hz are used as-is. No effects that add a frame. |
| X-04 scroll/zoom smoothness | Virtualization + raster previews keep the collection light; live canvases only where visible. |
| X-06 dark mode | Paper inverts (Phase 1). PencilKit's automatic ink-color adaptation is managed so **user ink colors are preserved** (store and re-apply chosen colors; opt out of auto-darkening per the canvas's interface style). |
| X-07 accessibility | VoiceOver labels on every tool/control; Dynamic Type in chrome; Reduce Motion on page transitions; sufficient contrast on the toolbar. |
| P2-11 Scribble | Works by default in the app's `UITextField`/`UITextView` (rename, search, tool/template fields); verified, not re-implemented. |
| X-10 autosave | §10 — continuous, debounced, force-saved on background/close. |
| X-13 undo | §7 — every user-visible mutation is undoable. |

## 12. Error Handling

| Failure | Behavior |
|---------|----------|
| Corrupt `.drawing` (decode throws) | That page opens blank-but-editable and is flagged "couldn't load this page's ink"; the file is preserved (never overwritten silently) so a later version can recover it. Other pages open normally. |
| Disk full / write fails during autosave | Surface a non-blocking alert; keep the in-memory drawing and retry on the next autosave tick; never drop the stroke. |
| `ShapeFitter` low confidence | No snap — the freehand stroke is kept as drawn. Snap is never destructive guesswork. |
| Notebook deleted/moved while open | UIDocument file coordination detects it; close gracefully back to the library with a message. |

## 13. Testing

- **`SketchCanvas` unit tests (host):** `ShapeFitter` golden point-sets → expected
  primitive (line/arrow/rect/ellipse/triangle, plus "no-snap" negatives);
  `ToolModel`/`ToolSettings` persistence round-trip; pen→ink-type mapping.
- **`SketchbookFormat` tests:** `PKDrawing` `Data` round-trip; per-page read/write
  on temp packages; dirty-page incremental save (only changed pages rewritten);
  lazy open reads only manifest + first page.
- **Performance test:** a generated 200-page notebook opens its first page in <1 s
  (P2-13), asserted against a measured budget.
- **UI test (critical path):** open a notebook → draw with each of the four pens →
  switch to pixel eraser and erase → add a page → undo/redo several steps → reopen
  the notebook and confirm ink persisted on the right pages.

## 14. Out of Scope for Phase 2

Deferred to their own phases per BIBLE §5: **lasso selection / move / resize /
rotate (P3-05)**, content objects — images, shapes-as-objects, text boxes (Phase 3),
PDF import/annotation (Phase 4), other imports (Phase 5), handwriting recognition &
search (Phase 6), export (Phase 7), iCloud sync (Phase 8 — though §10's file
coordination prepares for it), audio (Phase 9). The toolbar is laid out to admit the
Phase 3 lasso and object tools without restructuring.
