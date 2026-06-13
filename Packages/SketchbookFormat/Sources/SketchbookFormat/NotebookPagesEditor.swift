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
        // File first (filesystem-as-truth ordering): if it fails we throw before
        // mutating the manifest, leaving it untouched.
        try store.createEmptyPageFile(for: id)
        manifest.pages.insert(entry, at: insertIndex)
        return id
    }

    /// Removes the page entry and its drawing file.
    ///
    /// Error precedence: `lastPage` is checked first (guard count > 1), then
    /// `pageNotFound` (guard index exists). This means a call that would hit
    /// both — deleting the only page by an unknown id — returns `.lastPage`.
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
