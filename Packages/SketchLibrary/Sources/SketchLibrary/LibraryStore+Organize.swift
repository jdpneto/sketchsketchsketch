import Foundation
import SwiftData
import SketchbookFormat

extension LibraryStore {
    // MARK: - Rename

    public func renameNotebook(id: UUID, to newTitle: String) throws {
        let record = try notebookRecord(id: id)
        guard newTitle != record.title else { return }
        var pkg = try SketchbookPackage.open(at: packageURL(id: id, folderPath: record.folderPath))
        pkg.manifest.title = newTitle
        try pkg.writeManifest()
        record.title = newTitle
        record.modifiedAt = pkg.manifest.modifiedAt
        try modelContext.save()
    }

    /// Returns the folder's new path. Rewrites descendant record paths.
    @discardableResult
    public func renameFolder(path: String, to requested: String) throws -> String {
        let record = try folderRecord(path: path)
        let cleaned = try sanitizedFolderName(requested)
        guard cleaned != record.name else { return path }   // no-op rename
        let newName = availableFolderName(cleaned, in: record.parentPath)
        let newPath = record.parentPath.isEmpty ? newName : "\(record.parentPath)/\(newName)"
        try FileManager.default.moveItem(at: directoryURL(forFolder: path),
                                         to: directoryURL(forFolder: newPath))
        try repathSubtree(from: path, to: newPath)
        return newPath
    }

    // MARK: - Move

    public func moveNotebook(id: UUID, toFolder destination: String) throws {
        guard FileManager.default.fileExists(atPath: directoryURL(forFolder: destination).path)
        else { throw LibraryError.folderNotFound(destination) }
        let record = try notebookRecord(id: id)
        guard record.folderPath != destination else { return }
        try FileManager.default.moveItem(
            at: packageURL(id: id, folderPath: record.folderPath),
            to: packageURL(id: id, folderPath: destination))
        record.folderPath = destination
        try modelContext.save()
    }

    public func moveFolder(path: String, toFolder destination: String) throws {
        guard destination != path, !destination.hasPrefix(path + "/") else {
            throw LibraryError.invalidName(destination) // can't move into own subtree
        }
        guard FileManager.default.fileExists(atPath: directoryURL(forFolder: destination).path)
        else { throw LibraryError.folderNotFound(destination) }
        let record = try folderRecord(path: path)
        guard record.parentPath != destination else { return }   // already there
        let newName = availableFolderName(record.name, in: destination)
        let newPath = destination.isEmpty ? newName : "\(destination)/\(newName)"
        try FileManager.default.moveItem(at: directoryURL(forFolder: path),
                                         to: directoryURL(forFolder: newPath))
        try repathSubtree(from: path, to: newPath)
    }

    /// Index-only path rewrite after a directory move/rename (FS already done).
    func repathSubtree(from oldPath: String, to newPath: String) throws {
        let oldPrefix = oldPath + "/"
        for record in try modelContext.fetch(FetchDescriptor<FolderRecord>()) {
            if record.path == oldPath {
                record.path = newPath
                record.name = (newPath as NSString).lastPathComponent
                record.parentPath = (newPath as NSString).deletingLastPathComponent
            } else if record.path.hasPrefix(oldPrefix) {
                record.path = newPath + "/" + String(record.path.dropFirst(oldPrefix.count))
                record.parentPath = (record.path as NSString).deletingLastPathComponent
            }
        }
        for record in try modelContext.fetch(FetchDescriptor<NotebookRecord>()) {
            if record.folderPath == oldPath {
                record.folderPath = newPath
            } else if record.folderPath.hasPrefix(oldPrefix) {
                record.folderPath = newPath + "/" + String(record.folderPath.dropFirst(oldPrefix.count))
            }
        }
        try modelContext.save()
    }

    // MARK: - Duplicate

    public func duplicateNotebook(id: UUID) throws -> NotebookInfo {
        let record = try notebookRecord(id: id)
        let sourceURL = packageURL(id: id, folderPath: record.folderPath)
        var manifest = try SketchbookPackage.open(at: sourceURL).manifest
        manifest.id = UUID()
        manifest.title = record.title + " copy"
        manifest.createdAt = Date()
        manifest.favorite = false
        manifest.lastOpenedAt = nil
        let destURL = packageURL(id: manifest.id, folderPath: record.folderPath)
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        var pkg = SketchbookPackage(url: destURL, manifest: manifest)
        try pkg.writeManifest()
        pkg = try SketchbookPackage.open(at: destURL)
        let copy = NotebookRecord(id: manifest.id, title: manifest.title,
                                  folderPath: record.folderPath, tags: manifest.tags,
                                  favorite: false, cover: manifest.cover,
                                  modifiedAt: pkg.manifest.modifiedAt, lastOpenedAt: nil)
        modelContext.insert(copy)
        try modelContext.save()
        return info(from: copy)
    }
}
