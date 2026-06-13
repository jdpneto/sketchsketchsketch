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

    // `nonisolated` so the lock-guarded (`@Sendable`) closures in the page ops can
    // log on a failure branch; `Logger` is `Sendable`, so this is data-race-free.
    private nonisolated static let log = Logger(subsystem: "com.davidneto.sketchsketchsketch",
                                                category: "SketchbookDocument")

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

    /// Inserts a new page and returns its id. The id is pre-generated and passed to
    /// the editor so the contract stays non-throwing: on success we cache its empty
    /// drawing, mark dirty, and autosave; on failure we log and create no cache entry
    /// (the returned id is simply absent from `manifest.pages`).
    @discardableResult
    func addPage(at index: Int?, paperOverride: PaperSpec?) -> UUID {
        let id = UUID()
        let inserted = state.withLock { s -> Bool in
            do {
                try NotebookPagesEditor.addPage(
                    to: &s.manifest, at: index, paperOverride: paperOverride, store: s.store, id: id)
                s.drawingCache[id] = Data()
                s.manifestDirty = true
                return true
            } catch {
                Self.log.error("addPage failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        guard inserted else { return id }
        syncManifest()
        updateChangeCount(.done)
        return id
    }

    func deletePage(id: UUID) {
        let deleted = state.withLock { s -> Bool in
            do {
                try NotebookPagesEditor.deletePage(from: &s.manifest, id: id, store: s.store)
                s.drawingCache[id] = nil
                s.dirtyPages.remove(id)
                s.manifestDirty = true
                return true
            } catch {
                Self.log.error("deletePage failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        guard deleted else { return }
        syncManifest()
        updateChangeCount(.done)
    }

    func movePage(from: Int, to: Int) {
        let moved = state.withLock { s -> Bool in
            do {
                try NotebookPagesEditor.movePage(in: &s.manifest, from: from, to: to)
                s.manifestDirty = true
                return true
            } catch {
                Self.log.error("movePage failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        guard moved else { return }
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

    // MARK: - Load lifecycle (refresh the main-actor mirror after a background read)
    //
    // `read(from:)` is `nonisolated` and updates only the LOCKED manifest; it
    // cannot touch the `@MainActor manifest` mirror, so after a load the mirror
    // would still hold the pre-read value. `open`/`revert` are overridden here to
    // re-`syncManifest()` once the load finishes, pulling the freshly-read manifest
    // into the mirror.
    //
    // `UIDocument` is `@_nonSendable` and its `open`/`revert` completion is
    // `@Sendable` and nonisolated, so that closure cannot capture `self` (non-
    // Sendable) or the caller's non-Sendable handler directly. We capture both as
    // `nonisolated(unsafe)` locals — safe because the closure body runs entirely
    // inside `MainActor.assumeIsolated`, and `UIDocument` documents that it invokes
    // this completion on the calling queue, which is the main queue (these methods
    // are part of the `@MainActor` UI-facing API). So every use of `self` / the
    // handler happens on the main actor, never concurrently.

    /// Open the document, then refresh the main-actor `manifest` mirror so callers
    /// see the manifest produced by `read(from:)` rather than the pre-open snapshot.
    override func open(completionHandler: ((Bool) -> Void)? = nil) {
        nonisolated(unsafe) let me = self
        nonisolated(unsafe) let handler = completionHandler
        super.open { success in
            MainActor.assumeIsolated {
                if success { me.syncManifest() }
                handler?(success)
            }
        }
    }

    /// Revert to on-disk contents (another `read(from:)`), then refresh the mirror.
    override func revert(toContentsOf url: URL, completionHandler: ((Bool) -> Void)? = nil) {
        nonisolated(unsafe) let me = self
        nonisolated(unsafe) let handler = completionHandler
        super.revert(toContentsOf: url) { success in
            MainActor.assumeIsolated {
                if success { me.syncManifest() }
                handler?(success)
            }
        }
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
    ///
    /// Limitation: this writes only dirty pages, which is correct for autosave
    /// *in place* (`url == originalContentsURL`). A true Save-As to a different
    /// `url` would also need every *clean* page file copied from `originalContentsURL`
    /// into the new package, since those bytes live only at the old location. That
    /// copy is out of scope for Phase 2 autosave and is intentionally not done here.
    override nonisolated func writeContents(_ contents: Any, to url: URL,
                                            for saveOperation: UIDocument.SaveOperation,
                                            originalContentsURL: URL?) throws {
        let target = PageDrawingStore(packageURL: url)
        let fm = FileManager.default
        // Ensure the package skeleton exists for first-time saves to a new URL.
        try fm.createDirectory(at: url.appendingPathComponent("pages", isDirectory: true),
                               withIntermediateDirectories: true)

        // DATA-INTEGRITY: when UIDocument performs a "safe save" it writes to a NEW
        // temporary `url` and then atomically swaps it over `originalContentsURL`.
        // We only write *dirty* pages below, so without this the temp package would
        // be missing every clean page (and possibly the manifest) — the swap would
        // then drop pages and could leave the notebook unreadable ("needs repair").
        // Make `url` a COMPLETE copy of the existing package first, then overlay our
        // changes on top. (In-place overwrites have url == originalContentsURL and
        // skip this.)
        if let original = originalContentsURL, original != url,
           fm.fileExists(atPath: original.path) {
            let items = (try? fm.contentsOfDirectory(
                at: original, includingPropertiesForKeys: nil)) ?? []
            for item in items {
                let dest = url.appendingPathComponent(item.lastPathComponent)
                if fm.fileExists(atPath: dest.path) { try? fm.removeItem(at: dest) }
                try? fm.copyItem(at: item, to: dest)
            }
        }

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
