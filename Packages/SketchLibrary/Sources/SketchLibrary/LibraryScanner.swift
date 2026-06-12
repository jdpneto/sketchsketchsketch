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
    /// Skips inserting a FolderRecord when folderPath is empty (the Library
    /// root is not a named folder). Corrupt packages are recorded in
    /// `damaged`, never silently indexed.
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
