# Phase 1 — Foundation & Library: Design

**Status:** Approved design. Implements BIBLE.md requirements P1-01–P1-14 under
cross-cutting requirements X-01–X-13.
**Date:** 2026-06-12

## Decisions Made During Brainstorm

| Decision | Choice |
|----------|--------|
| Library layout | Sidebar + grid (Files-app style): persistent sidebar with Recents, Favorites, Trash, folder tree, Tags; notebook-cover grid in the detail pane. |
| Storage visibility | App-private (Application Support). Notebooks are NOT exposed in the Files app; sharing happens via export (Phase 7). |
| Delete model | Trash with restore; items auto-delete 30 days after trashing. Auto-empty runs at launch, off the main thread. |
| Storage architecture | Real directory tree as truth + derived SwiftData index (rebuildable cache). |
| Default page size | A4 (US Letter also offered). |

## 1. On-Disk Layout

Rooted in Application Support (this root becomes the iCloud ubiquity container
root in Phase 8 — nothing here may depend on a fixed absolute path):

```
Library/                      # truth: directory tree IS the folder tree
  <FolderName>/
    .folder.json              # { favorite: Bool, createdAt }  — display name = directory name
    <UUID>.sketchbook/        # notebook file package
Trash/
  <UUID>.sketchbook/
  <UUID>.trashinfo.json       # { originalPath, trashedAt }
Templates/
  <UUID>.<ext> + templates.json   # user-imported custom papers (P1-10)
```

- Folder rename = atomic directory rename. Sibling name collisions resolved by
  prompting with a suffixed suggestion ("University 2").
- Notebook packages are named by UUID; the user-visible title lives in the
  manifest, so renaming a notebook never touches the filesystem.
- Thumbnails are a regenerable cache under Caches/ (never inside packages).

## 2. The `.sketchbook` Package

A file package managed by a `UIDocument` subclass (autosave, atomic writes,
NSFileCoordination — required later for iCloud).

```
manifest.json
pages/<pageUUID>.drawing      # PKDrawing data; created empty in Phase 1
assets/                       # reserved (Phase 3+); custom paper copied here on use
```

`manifest.json` (formatVersion 1):

```json
{
  "formatVersion": 1,
  "id": "UUID",
  "title": "Calc Notes",
  "createdAt": "ISO8601", "modifiedAt": "ISO8601", "lastOpenedAt": "ISO8601",
  "tags": ["exam", "lecture"],
  "favorite": false,
  "cover": "red",
  "paper": { "template": "ruled|blank|grid|dotted|custom", "customRef": "assets/…", "size": "a4|letter", "orientation": "portrait|landscape" },
  "pages": [ { "id": "pageUUID", "paperOverride": null } ]
}
```

Versioning policy (X-11): refuse to open packages with a newer `formatVersion`
(clear message); migrate older versions forward on open.

Custom templates are copied into the package's `assets/` when used, so every
package is self-contained and portable.

## 3. Library Index (SwiftData)

Entities: `NotebookRecord` (id, title, folderPath, tags, favorite, modifiedAt,
lastOpenedAt, coverId) and `FolderRecord` (path, name, favorite). Tags are
derived from notebook records (no separate authoritative tag store; rename/delete
tag = bulk manifest update through LibraryStore).

The index is a pure cache:

- **All mutations** go through one `LibraryStore` actor: filesystem operation
  first; index updated only if the FS op succeeded.
- **Launch drift check:** cheap scan comparing directory mtimes/entry counts;
  mismatch triggers reconciliation of the affected subtree.
- **Full rebuild** (recovery path + first launch): walk `Library/`, parse
  manifests and `.folder.json` files. Everything user-visible — including
  recents via manifest `lastOpenedAt` — survives a rebuild.

## 4. Module Structure

| Unit | Purpose | Depends on |
|------|---------|------------|
| `SketchbookFormat` (local SPM pkg) | Manifest Codable types, package read/write, `UIDocument` subclass, version gates/migration | Foundation, UIKit |
| `SketchLibrary` (local SPM pkg) | `LibraryStore` actor, SwiftData index, trash, drift check/rebuild, title+tag search | `SketchbookFormat`, SwiftData |
| App target (SwiftUI) | Library UI, navigation, new-notebook sheet, page-view placeholder | both packages |

## 5. Library UI

- `NavigationSplitView`. Sidebar: Recents, Favorites, Trash, folder tree
  (`DisclosureGroup`), Tags. Detail: `LazyVGrid` of folder icons + notebook
  covers with thumbnails.
- Context menus on items: open, rename, move, duplicate, favorite, tags, delete.
- Drag and drop: items onto folders (grid or sidebar) to move.
- Toolbar: ＋ menu (New Notebook / New Folder), edit/select mode for bulk
  move/delete, sort control (name / date modified).
- `.searchable` filter over the index: notebook/folder titles and tags (P1-13;
  the full search engine is Phase 6).
- New-notebook sheet: title, cover picker (small built-in set of colored
  covers), paper picker (blank, ruled, grid, dotted, custom import), size
  (A4 default, Letter), orientation.
- Paper templates render programmatically (Core Graphics) so they adapt to dark
  mode (X-06) and any page size.
- Opening a notebook pushes a placeholder page view rendering the paper
  template read-only (P1-14). Phase 2 replaces it with the PencilKit canvas.
- Accessibility (X-07): VoiceOver labels on all grid items/controls, Dynamic
  Type in chrome, Reduce Motion respected.

## 6. Error Handling

| Failure | Behavior |
|---------|----------|
| Corrupted/unparseable manifest | Notebook shown in "needs repair" state; never silently dropped; repair = best-effort manifest reconstruction. |
| Newer formatVersion | Refuse to open with explanatory message. |
| Folder name collision | Prompt with suffixed suggestion. |
| Disk full / failed FS op | Alert; operation rolled back; index untouched. |
| Index/disk drift | Reconcile affected subtree at launch; manual "Rebuild Library Index" in settings as last resort. |

## 7. Testing

- `SketchbookFormat`: manifest round-trip, version refuse/migrate gates,
  package create/read/write on temp dirs.
- `SketchLibrary`: CRUD, move, duplicate, trash/restore/auto-empty (with
  injected clock), rebuild-from-disk equivalence, drift reconciliation,
  title/tag search — all on temp dirs with an in-memory SwiftData store.
- UI test (critical path): create notebook → appears in grid → rename →
  favorite → tag → delete → restore from Trash.
- Performance: startup-to-library measurement against X-02 (<2 s baseline).

## 8. Out of Scope for Phase 1

Inking (Phase 2), page objects (3), imports (4–5), search engine (6),
export (7), iCloud (8), audio (9). The page view is a placeholder only.
