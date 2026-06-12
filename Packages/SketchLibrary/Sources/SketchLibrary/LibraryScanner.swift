import Foundation
import SwiftData
import SketchbookFormat

public struct DamagedPackage: Identifiable, Equatable, Sendable {
    public var id: String { relativePath }
    public var relativePath: String   // relative to Library/
    public var reason: String
    /// UUID parsed from the package directory name; nil only if the name is not a valid UUID.
    public var notebookID: UUID?
}

extension LibraryStore {
    /// Detects structural drift only (folder paths + notebook IDs); content edits to an existing
    /// manifest are not detected — the store is the sole writer. Damaged packages are revalidated
    /// each call so repairs are picked up.
    public func reconcile() throws {
        // Revalidate damaged entries first (cheap — list is almost always tiny).
        for entry in damaged {
            let pkgURL = libraryURL.appendingPathComponent(entry.relativePath)
            let existsOnDisk = FileManager.default.fileExists(atPath: pkgURL.path)
            if !existsOnDisk {
                try rebuildIndex()
                return
            }
            if (try? SketchbookPackage.open(at: pkgURL)) != nil {
                // Package now opens cleanly — it was repaired.
                try rebuildIndex()
                return
            }
        }

        let (diskFolders, diskNotebookIDs) = try scanPaths()
        let indexFolders = Set(try modelContext.fetch(FetchDescriptor<FolderRecord>()).map(\.path))
        let indexNotebooks = Set(try modelContext.fetch(FetchDescriptor<NotebookRecord>()).map(\.id))
        // Include known-damaged UUIDs in the expected set so they don't appear as perpetual drift.
        let damagedIDs = Set(damaged.compactMap(\.notebookID))
        if diskFolders != indexFolders || diskNotebookIDs != indexNotebooks.union(damagedIDs) {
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

    /// Fresh as of the last rebuild/reconcile; repairing a file is detected on the next reconcile (bootstrap).
    public func damagedPackages() -> [DamagedPackage] { damaged }

    /// Fast walk collecting folder paths + notebook UUIDs (no manifest I/O).
    private func scanPaths() throws -> (folders: Set<String>, notebooks: Set<UUID>) {
        var folders: Set<String> = []
        var notebooks: Set<UUID> = []
        func walk(_ url: URL, path: String) throws {
            // Enumeration failure is treated as 'absent' — acceptable only because Library/ lives in the app's private container.
            let children = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for child in children {
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir else { continue }
                if child.pathExtension == SketchbookPackage.fileExtension,
                   let id = UUID(uuidString: child.deletingPathExtension().lastPathComponent) {
                    notebooks.insert(id)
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
    /// Skips inserting a FolderRecord when folderPath is empty (the Library
    /// root is not a named folder). Corrupt packages are recorded in
    /// `damaged`, never silently indexed.
    func indexSubtree(at url: URL, folderPath: String) throws {
        if !folderPath.isEmpty {
            let sidecar = url.appendingPathComponent(".folder.json")
            // Rebuild tolerates a corrupt .folder.json by resetting to defaults; the interactive setter
            // (setFolderFavorite) rejects it — a rebuild must never abort on one bad folder.
            let meta = (try? LibraryJSON.decode(FolderMetadata.self,
                                                from: Data(contentsOf: sidecar))) ?? FolderMetadata()
            modelContext.insert(FolderRecord(path: folderPath, favorite: meta.favorite))
        }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for child in children {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            if child.pathExtension == SketchbookPackage.fileExtension,
               UUID(uuidString: child.deletingPathExtension().lastPathComponent) != nil {
                do {
                    let m = try SketchbookPackage.open(at: child).manifest
                    modelContext.insert(NotebookRecord(
                        id: m.id, title: m.title, folderPath: folderPath,
                        tags: Self.normalizedTags(m.tags),
                        favorite: m.favorite, cover: m.cover, modifiedAt: m.modifiedAt,
                        lastOpenedAt: m.lastOpenedAt))
                } catch {
                    let rel = folderPath.isEmpty ? child.lastPathComponent
                                                 : "\(folderPath)/\(child.lastPathComponent)"
                    let nbID = UUID(uuidString: child.deletingPathExtension().lastPathComponent)
                    damaged.append(DamagedPackage(relativePath: rel, reason: "\(error)", notebookID: nbID))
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
