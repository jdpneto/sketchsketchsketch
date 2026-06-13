import Foundation
import UIKit
import os
import SketchbookFormat

/// The `.sketchbook` package as a `UIDocument` (Spec §10). It never loads all
/// pages: `read(from:)` parses only `manifest.json`, and page drawing bytes are
/// read on demand via `PageDrawingStore` and cached in memory. Saving writes
/// only the dirty pages plus the manifest, each atomically, so a 200-page
/// notebook autosaves a single edited page without rewriting the rest (P2-13).
///
/// **Concurrency.** The public, UI-facing API is `@MainActor` (it drives
/// `updateChangeCount(.done)` and feeds the manifest to the page collection),
/// but `UIDocument`'s `read(from:)` / `contents(forType:)` / `writeContents(...)`
/// override points are `nonisolated` — `UIDocument` invokes them on a background
/// queue. So the mutable persistence state (manifest, drawing cache, dirty set)
/// lives in a `Sendable`, lock-guarded `State` box that both the main-actor API
/// and the nonisolated overrides access safely, rather than in main-actor stored
/// properties the overrides could not legally touch.
@MainActor
final class SketchbookDocument: UIDocument {

    /// All persistence state, guarded by a single lock so the `@MainActor` API and
    /// the `nonisolated` UIDocument override points share it safely. `Sendable`
    /// because every field is (`URL`/`UUID`/`Data`/`NotebookManifest`/`PageDrawingStore`).
    private struct State: Sendable {
        var manifest: NotebookManifest
        var store: PageDrawingStore
        /// In-memory cache of page drawing data, keyed by page id. Absent = not yet read.
        var drawingCache: [UUID: Data] = [:]
        /// Pages whose cached drawing differs from disk and must be written on save.
        var dirtyPages: Set<UUID> = []
        /// True when the manifest (page list, paper, title, modifiedAt) must be rewritten.
        var manifestDirty = false
    }

    private let state: OSAllocatedUnfairLock<State>

    /// The current manifest snapshot (page list, paper, title). Read-only to callers;
    /// it is mutated only through the page/paper operations below.
    private(set) var manifest: NotebookManifest

    /// `manifest` is the one already parsed by `LibraryStore.openNotebook` so the
    /// document and the library agree on the page list without a second disk read.
    init(fileURL: URL, manifest: NotebookManifest) {
        self.manifest = manifest
        self.state = OSAllocatedUnfairLock(
            initialState: State(manifest: manifest,
                                store: PageDrawingStore(packageURL: fileURL)))
        super.init(fileURL: fileURL)
    }

    // MARK: - Lazy, cached per-page drawing access

    /// Page drawing bytes, read from disk on first access and cached. Returns
    /// empty `Data` if the page file is missing or unreadable (the page opens
    /// blank-but-editable; the file is never overwritten until the user draws).
    func drawingData(for pageID: UUID) -> Data {
        state.withLock { s in
            if let cached = s.drawingCache[pageID] { return cached }
            let data = (try? s.store.drawingData(for: pageID)) ?? Data()
            s.drawingCache[pageID] = data
            return data
        }
    }

    /// Records a new drawing for a page: updates the cache, marks the page dirty,
    /// and bumps the change count so UIDocument schedules a debounced autosave.
    func setDrawingData(_ data: Data, for pageID: UUID) {
        let changed = state.withLock { s -> Bool in
            guard s.drawingCache[pageID] != data else { return false }
            s.drawingCache[pageID] = data
            s.dirtyPages.insert(pageID)
            return true
        }
        guard changed else { return }
        updateChangeCount(.done)
    }

    // MARK: - Page operations (delegate to NotebookPagesEditor, then mark changed)

    @discardableResult
    func addPage(at index: Int?, paperOverride: PaperSpec?) -> UUID {
        let id = state.withLock { s -> UUID in
            let id = (try? NotebookPagesEditor.addPage(
                to: &s.manifest, at: index, paperOverride: paperOverride, store: s.store)) ?? UUID()
            s.drawingCache[id] = Data()
            s.manifestDirty = true
            return id
        }
        syncManifest()
        updateChangeCount(.done)
        return id
    }

    func deletePage(id: UUID) {
        state.withLock { s in
            try? NotebookPagesEditor.deletePage(from: &s.manifest, id: id, store: s.store)
            s.drawingCache[id] = nil
            s.dirtyPages.remove(id)
            s.manifestDirty = true
        }
        syncManifest()
        updateChangeCount(.done)
    }

    func movePage(from: Int, to: Int) {
        state.withLock { s in
            try? NotebookPagesEditor.movePage(in: &s.manifest, from: from, to: to)
            s.manifestDirty = true
        }
        syncManifest()
        updateChangeCount(.done)
    }

    // MARK: - Per-page paper template (P2-12)

    func paperSpec(forPageAt index: Int) -> PaperSpec {
        state.withLock { s in
            guard s.manifest.pages.indices.contains(index) else { return s.manifest.paper }
            return s.manifest.pages[index].paperOverride ?? s.manifest.paper
        }
    }

    func setPaperOverride(_ spec: PaperSpec?, forPageAt index: Int) {
        let changed = state.withLock { s -> Bool in
            guard s.manifest.pages.indices.contains(index) else { return false }
            s.manifest.pages[index].paperOverride = spec
            s.manifestDirty = true
            return true
        }
        guard changed else { return }
        syncManifest()
        updateChangeCount(.done)
    }

    /// Refresh the main-actor `manifest` snapshot from the locked state after a mutation.
    private func syncManifest() {
        manifest = state.withLock { $0.manifest }
    }

    // MARK: - UIDocument read/write (package directory, no FileWrapper snapshot)
    //
    // These three override points are `nonisolated` (UIDocument calls them on a
    // background queue), so they touch only the lock-guarded `state` and do pure
    // filesystem IO — never UIKit or `updateChangeCount`.

    /// Open: parse `manifest.json` only. Page drawings stay on disk until a page
    /// is shown (`drawingData(for:)`), so opening cost is O(manifest), not O(pages).
    override nonisolated func read(from url: URL) throws {
        let pkg = try SketchbookPackage.open(at: url)
        state.withLock { s in
            s.store = PageDrawingStore(packageURL: url)
            s.manifest = pkg.manifest
            s.drawingCache.removeAll()
            s.dirtyPages.removeAll()
            s.manifestDirty = false
        }
    }

    /// `UIDocument` requires a non-nil `contents` token; we manage the directory
    /// ourselves in `writeContents`, so the token is unused. Return an empty `Data`.
    override nonisolated func contents(forType typeName: String) throws -> Any {
        Data()
    }

    /// Save: write only dirty pages and (if changed) the manifest, each atomically,
    /// into the existing package directory. Unchanged page files are left untouched.
    override nonisolated func writeContents(_ contents: Any, to url: URL,
                                            for saveOperation: UIDocument.SaveOperation,
                                            originalContentsURL: URL?) throws {
        let target = PageDrawingStore(packageURL: url)
        let fm = FileManager.default
        // Ensure the package skeleton exists for first-time saves to a new URL.
        try fm.createDirectory(at: url.appendingPathComponent("pages", isDirectory: true),
                               withIntermediateDirectories: true)

        // Snapshot the pages to write and clear the dirty set atomically, so a
        // concurrent edit after this point re-dirties the page for the next save.
        let pendingPages: [UUID: Data] = state.withLock { s in
            var pending: [UUID: Data] = [:]
            for pageID in s.dirtyPages { pending[pageID] = s.drawingCache[pageID] ?? Data() }
            s.dirtyPages.removeAll()
            return pending
        }
        for (pageID, data) in pendingPages {
            try target.writeDrawingData(data, for: pageID)
        }

        let shouldWriteManifest = state.withLock { $0.manifestDirty } || saveOperation == .forCreating
        if shouldWriteManifest {
            let manifestToWrite = state.withLock { $0.manifest }
            var pkg = SketchbookPackage(url: url, manifest: manifestToWrite)
            try pkg.writeManifest()            // bumps modifiedAt and writes atomically
            let bumpedModifiedAt = pkg.manifest.modifiedAt
            state.withLock { s in
                // Keep our copy's modifiedAt in sync without clobbering edits made
                // after the snapshot: only the manifest's timestamp is refreshed here.
                s.manifest.modifiedAt = bumpedModifiedAt
                s.manifestDirty = false
            }
        }
    }
}
