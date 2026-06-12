import Foundation
import SwiftData
import SketchbookFormat

extension LibraryStore {
    // MARK: - Tag Normalization

    /// Trims whitespace, drops empties, order-preserving dedupe. Shared by setTags and indexSubtree.
    static func normalizedTags(_ tags: [String]) -> [String] {
        let cleaned = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        return cleaned.filter { seen.insert($0).inserted }
    }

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
        var meta: FolderMetadata
        if FileManager.default.fileExists(atPath: sidecarURL.path) {
            meta = try LibraryJSON.decode(FolderMetadata.self, from: Data(contentsOf: sidecarURL))
        } else {
            meta = FolderMetadata()
        }
        meta.favorite = favorite
        try LibraryJSON.encode(meta).write(to: sidecarURL, options: .atomic)
        record.favorite = favorite
        try modelContext.save()
    }

    public func favorites() throws -> (folders: [FolderInfo], notebooks: [NotebookInfo]) {
        let folderFD = FetchDescriptor<FolderRecord>(
            predicate: #Predicate { $0.favorite }, sortBy: [SortDescriptor(\FolderRecord.name)])
        let notebookFD = FetchDescriptor<NotebookRecord>(
            predicate: #Predicate { $0.favorite }, sortBy: [SortDescriptor(\NotebookRecord.title)])
        return (try modelContext.fetch(folderFD).map {
                    FolderInfo(path: $0.path, name: $0.name, favorite: true)
                },
                try modelContext.fetch(notebookFD).map(info(from:)))
    }

    // MARK: - Tags (derived from notebooks; no separate tag store — spec §3)

    public func setTags(id: UUID, tags: [String]) throws {
        let deduped = Self.normalizedTags(tags)
        let record = try notebookRecord(id: id)
        var pkg = try SketchbookPackage.open(at: packageURL(id: id, folderPath: record.folderPath))
        pkg.manifest.tags = deduped
        try pkg.writeManifest(touch: false)
        record.tags = deduped
        try modelContext.save()
    }

    public func allTags() throws -> [String] {
        let records = try modelContext.fetch(FetchDescriptor<NotebookRecord>())
        return Array(Set(records.flatMap(\.tags))).sorted()
    }

    public func notebooks(tagged tag: String) throws -> [NotebookInfo] {
        // Array-contains isn't expressible in #Predicate; filter in memory.
        try modelContext.fetch(FetchDescriptor<NotebookRecord>(sortBy: [SortDescriptor(\NotebookRecord.title)]))
            .filter { $0.tags.contains(tag) }.map(info(from:))
    }

    public func renameTag(_ old: String, to new: String) throws {
        try retagAll { tags in tags.map { $0 == old ? new : $0 } }
    }

    public func deleteTag(_ tag: String) throws {
        try retagAll { tags in tags.filter { $0 != tag } }
    }

    private func retagAll(_ transform: ([String]) -> [String]) throws {
        // Partial failure: manifests written so far remain on disk; index save is deferred to end.
        // Consistency restored by the index-rebuild pass (Task 10) on next launch.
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
