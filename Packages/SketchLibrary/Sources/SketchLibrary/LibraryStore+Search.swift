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
        guard limit > 0 else { return [] }
        var fd = FetchDescriptor<NotebookRecord>(
            predicate: #Predicate { $0.lastOpenedAt != nil },
            sortBy: [SortDescriptor(\NotebookRecord.lastOpenedAt, order: .reverse)])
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
            FetchDescriptor<FolderRecord>(sortBy: [SortDescriptor(\FolderRecord.name)]))
            .filter { matches($0.name) }
            .map { FolderInfo(path: $0.path, name: $0.name, favorite: $0.favorite) }
        let notebooks = try modelContext.fetch(
            FetchDescriptor<NotebookRecord>(sortBy: [SortDescriptor(\NotebookRecord.title)]))
            .filter { record in matches(record.title) || record.tags.contains(where: matches) }
            .map(info(from:))
        return SearchResults(folders: folders, notebooks: notebooks)
    }
}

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
