import Foundation
import SwiftData
import SketchbookFormat

public struct TrashItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case notebook, folder }
    public var id: UUID
    public var kind: Kind
    public var displayName: String
    public var originalParent: String
    public var trashedAt: Date
}

struct TrashInfo: Codable {
    var kind: TrashItem.Kind
    var payloadName: String     // directory name inside the payload dir
    var displayName: String
    var originalParent: String  // folder path the item lived in
    var trashedAt: Date
}

extension LibraryStore {
    public static let trashRetention: TimeInterval = 30 * 24 * 3600

    public func trashNotebook(id: UUID, now: Date = Date()) throws {
        let record = try notebookRecord(id: id)
        let info = TrashInfo(kind: .notebook,
                             payloadName: "\(id.uuidString).\(SketchbookPackage.fileExtension)",
                             displayName: record.title,
                             originalParent: record.folderPath, trashedAt: now)
        try moveToTrash(itemAt: packageURL(id: id, folderPath: record.folderPath), info: info)
        modelContext.delete(record)
        try modelContext.save()
    }

    public func trashFolder(path: String, now: Date = Date()) throws {
        let record = try folderRecord(path: path)
        let info = TrashInfo(kind: .folder, payloadName: record.name,
                             displayName: record.name,
                             originalParent: record.parentPath, trashedAt: now)
        try moveToTrash(itemAt: directoryURL(forFolder: path), info: info)
        // Drop the whole subtree from the index.
        let prefix = path + "/"
        for r in try modelContext.fetch(FetchDescriptor<FolderRecord>())
        where r.path == path || r.path.hasPrefix(prefix) { modelContext.delete(r) }
        for r in try modelContext.fetch(FetchDescriptor<NotebookRecord>())
        where r.folderPath == path || r.folderPath.hasPrefix(prefix) { modelContext.delete(r) }
        try modelContext.save()
    }

    private func moveToTrash(itemAt sourceURL: URL, info: TrashInfo) throws {
        let trashID = UUID()
        let payloadDir = trashURL.appendingPathComponent(trashID.uuidString, isDirectory: true)
        let sidecarURL = trashURL.appendingPathComponent("\(trashID.uuidString).trashinfo.json")
        let fm = FileManager.default
        // Step 1: create payload directory.
        try fm.createDirectory(at: payloadDir, withIntermediateDirectories: true)
        var succeeded = false
        defer {
            if !succeeded {
                try? fm.removeItem(at: sidecarURL)
                try? fm.removeItem(at: payloadDir)
            }
        }
        // Step 2: write sidecar atomically BEFORE moving the payload.
        try LibraryJSON.encode(info).write(to: sidecarURL, options: .atomic)
        // Step 3: move payload into the payload directory.
        try fm.moveItem(at: sourceURL,
                        to: payloadDir.appendingPathComponent(info.payloadName))
        succeeded = true
    }

    /// Scanned from disk on demand; trash has no index records.
    public func trashItems() throws -> [TrashItem] {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil)) ?? []
        return entries.filter { $0.lastPathComponent.hasSuffix(".trashinfo.json") }
            .compactMap { url -> TrashItem? in
                guard let idString = url.lastPathComponent.components(separatedBy: ".").first,
                      let id = UUID(uuidString: idString),
                      let data = try? Data(contentsOf: url),
                      let info = try? LibraryJSON.decode(TrashInfo.self, from: data)
                else { return nil }
                return TrashItem(id: id, kind: info.kind, displayName: info.displayName,
                                 originalParent: info.originalParent, trashedAt: info.trashedAt)
            }
            .sorted { $0.trashedAt > $1.trashedAt }
    }

    public func restore(trashID: UUID) throws {
        let infoURL = trashURL.appendingPathComponent("\(trashID.uuidString).trashinfo.json")
        let info = try LibraryJSON.decode(TrashInfo.self, from: Data(contentsOf: infoURL))
        let payload = trashURL.appendingPathComponent(trashID.uuidString, isDirectory: true)
            .appendingPathComponent(info.payloadName)
        // Recreate missing ancestors (also re-registers them in the index).
        var parent = ""
        for component in info.originalParent.split(separator: "/").map(String.init) {
            let next = parent.isEmpty ? component : "\(parent)/\(component)"
            if !FileManager.default.fileExists(atPath: directoryURL(forFolder: next).path) {
                _ = try createFolder(named: component, in: parent)
            }
            parent = next
        }
        var destination = directoryURL(forFolder: info.originalParent)
            .appendingPathComponent(info.payloadName)
        if info.kind == .folder {
            let name = availableFolderName(info.payloadName, in: info.originalParent)
            destination = directoryURL(forFolder: info.originalParent).appendingPathComponent(name)
        }
        try FileManager.default.moveItem(at: payload, to: destination)
        try reindex(restoredAt: destination, kind: info.kind, parent: info.originalParent)
        try deleteTrashEntry(trashID)
    }

    public func deletePermanently(trashID: UUID) throws {
        try deleteTrashEntry(trashID)
    }

    public func emptyExpired(now: Date = Date()) throws {
        for item in try trashItems() where now.timeIntervalSince(item.trashedAt) > Self.trashRetention {
            try deleteTrashEntry(item.id)
        }
    }

    private func deleteTrashEntry(_ trashID: UUID) throws {
        let fm = FileManager.default
        var firstError: Error?
        let payload = trashURL.appendingPathComponent(trashID.uuidString, isDirectory: true)
        if fm.fileExists(atPath: payload.path) {
            do { try fm.removeItem(at: payload) } catch { firstError = error }
        }
        let sidecar = trashURL.appendingPathComponent("\(trashID.uuidString).trashinfo.json")
        if fm.fileExists(atPath: sidecar.path) {
            do { try fm.removeItem(at: sidecar) } catch { firstError = firstError ?? error }
        }
        if let firstError { throw firstError }
    }

    /// Re-add restored item(s) to the index by reading them back from disk.
    private func reindex(restoredAt url: URL, kind: TrashItem.Kind, parent: String) throws {
        switch kind {
        case .notebook:
            let pkg = try SketchbookPackage.open(at: url)
            let m = pkg.manifest
            modelContext.insert(NotebookRecord(id: m.id, title: m.title, folderPath: parent,
                                               tags: m.tags, favorite: m.favorite, cover: m.cover,
                                               modifiedAt: m.modifiedAt, lastOpenedAt: m.lastOpenedAt))
            try modelContext.save()
        case .folder:
            let name = url.lastPathComponent
            let path = parent.isEmpty ? name : "\(parent)/\(name)"
            try indexSubtree(at: url, folderPath: path)
        }
    }
}

extension LibraryStore {
    /// Walks a folder directory and inserts records for it and everything below.
    /// NOTE: Task 10 relocates this into LibraryScanner.swift.
    func indexSubtree(at url: URL, folderPath: String) throws {
        let sidecar = url.appendingPathComponent(".folder.json")
        let meta = (try? LibraryJSON.decode(FolderMetadata.self,
                                            from: Data(contentsOf: sidecar))) ?? FolderMetadata()
        modelContext.insert(FolderRecord(path: folderPath, favorite: meta.favorite))
        let children = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for child in children {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            if child.pathExtension == SketchbookPackage.fileExtension {
                if let pkg = try? SketchbookPackage.open(at: child) {
                    let m = pkg.manifest
                    modelContext.insert(NotebookRecord(
                        id: m.id, title: m.title, folderPath: folderPath, tags: m.tags,
                        favorite: m.favorite, cover: m.cover, modifiedAt: m.modifiedAt,
                        lastOpenedAt: m.lastOpenedAt))
                }
            } else {
                try indexSubtree(at: child,
                                 folderPath: folderPath.isEmpty ? child.lastPathComponent
                                                               : "\(folderPath)/\(child.lastPathComponent)")
            }
        }
        try modelContext.save()
    }
}
