import Foundation
import SwiftData
import SketchbookFormat

/// Single mutation gateway for the library. Filesystem first, index second
/// (the index is a rebuildable cache — see spec §3).
public actor LibraryStore: ModelActor {
    public nonisolated let modelContainer: ModelContainer
    public nonisolated let modelExecutor: any ModelExecutor
    public let rootURL: URL
    var damaged: [DamagedPackage] = []

    public init(rootURL: URL, modelContainer: ModelContainer) {
        self.rootURL = rootURL
        self.modelContainer = modelContainer
        self.modelExecutor = DefaultSerialModelExecutor(modelContext: ModelContext(modelContainer))
    }

    public var libraryURL: URL { rootURL.appendingPathComponent("Library", isDirectory: true) }
    public var trashURL: URL { rootURL.appendingPathComponent("Trash", isDirectory: true) }
    public var templatesURL: URL { rootURL.appendingPathComponent("Templates", isDirectory: true) }

    func directoryURL(forFolder path: String) -> URL {
        path.isEmpty ? libraryURL : libraryURL.appendingPathComponent(path, isDirectory: true)
    }

    func packageURL(id: UUID, folderPath: String) -> URL {
        directoryURL(forFolder: folderPath)
            .appendingPathComponent("\(id.uuidString).\(SketchbookPackage.fileExtension)",
                                    isDirectory: true)
    }

    public func bootstrap() throws {
        let fm = FileManager.default
        for url in [libraryURL, trashURL, templatesURL] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try reconcile()
        // Best-effort: an un-deletable expired trash item must not block launch.
        try? emptyExpired()
    }

    // MARK: - Naming

    /// Trims, replaces "/", rejects empty/"."/"..". Shared by create and rename paths.
    func sanitizedFolderName(_ requested: String) throws -> String {
        let sanitized = requested.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !sanitized.isEmpty, sanitized != ".", sanitized != ".." else {
            throw LibraryError.invalidName(requested)
        }
        guard (sanitized as NSString).pathExtension.lowercased() != SketchbookPackage.fileExtension else {
            throw LibraryError.invalidName(requested)
        }
        return sanitized
    }

    /// "Work" -> "Work 2" -> "Work 3" until unique among sibling directories.
    func availableFolderName(_ requested: String, in parent: String) -> String {
        let trimmed = requested.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let parentURL = directoryURL(forFolder: parent)
        var candidate = trimmed
        var n = 2
        while FileManager.default.fileExists(atPath: parentURL.appendingPathComponent(candidate).path) {
            candidate = "\(trimmed) \(n)"
            n += 1
        }
        return candidate
    }

    // MARK: - Create

    public func createFolder(named requested: String, in parent: String) throws -> FolderInfo {
        let sanitized = try sanitizedFolderName(requested)
        if !parent.isEmpty {
            guard FileManager.default.fileExists(atPath: directoryURL(forFolder: parent).path)
            else { throw LibraryError.folderNotFound(parent) }
        }
        let name = availableFolderName(sanitized, in: parent)
        let path = parent.isEmpty ? name : "\(parent)/\(name)"
        let url = directoryURL(forFolder: path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let meta = FolderMetadata()
        try LibraryJSON.encode(meta).write(to: url.appendingPathComponent(".folder.json"),
                                           options: .atomic)
        let record = FolderRecord(path: path, favorite: meta.favorite)
        modelContext.insert(record)
        // FS op already succeeded; if save() throws, disk is truth and reconcile (Task 10) recovers the index.
        try modelContext.save()
        return FolderInfo(path: path, name: name, favorite: false)
    }

    public func createNotebook(titled title: String, in folderPath: String,
                               paper: PaperSpec, cover: String) throws -> NotebookInfo {
        guard FileManager.default.fileExists(atPath: directoryURL(forFolder: folderPath).path)
        else { throw LibraryError.folderNotFound(folderPath) }
        let pkg = try SketchbookPackage.create(in: directoryURL(forFolder: folderPath),
                                               title: title, paper: paper, cover: cover)
        let record = NotebookRecord(id: pkg.manifest.id, title: title, folderPath: folderPath,
                                    tags: [], favorite: false, cover: cover,
                                    modifiedAt: pkg.manifest.modifiedAt, lastOpenedAt: nil)
        modelContext.insert(record)
        // FS op already succeeded; if save() throws, disk is truth and reconcile (Task 10) recovers the index.
        try modelContext.save()
        return info(from: record)
    }

    // MARK: - Queries

    func info(from r: NotebookRecord) -> NotebookInfo {
        NotebookInfo(id: r.id, title: r.title, folderPath: r.folderPath, tags: r.tags,
                     favorite: r.favorite, cover: r.cover, modifiedAt: r.modifiedAt,
                     lastOpenedAt: r.lastOpenedAt)
    }

    func notebookRecord(id: UUID) throws -> NotebookRecord {
        let idCopy = id
        var fd = FetchDescriptor<NotebookRecord>(predicate: #Predicate { $0.id == idCopy })
        fd.fetchLimit = 1
        guard let record = try modelContext.fetch(fd).first else {
            throw LibraryError.notebookNotFound(id)
        }
        return record
    }

    func folderRecord(path: String) throws -> FolderRecord {
        let pathCopy = path
        var fd = FetchDescriptor<FolderRecord>(predicate: #Predicate { $0.path == pathCopy })
        fd.fetchLimit = 1
        guard let record = try modelContext.fetch(fd).first else {
            throw LibraryError.folderNotFound(path)
        }
        return record
    }

    public func notebooks(in folderPath: String) throws -> [NotebookInfo] {
        let folderPathCopy = folderPath
        let fd = FetchDescriptor<NotebookRecord>(
            predicate: #Predicate { $0.folderPath == folderPathCopy },
            sortBy: [SortDescriptor(\NotebookRecord.title)])
        return try modelContext.fetch(fd).map(info(from:))
    }

    public func folders(in parent: String) throws -> [FolderInfo] {
        let parentCopy = parent
        let fd = FetchDescriptor<FolderRecord>(
            predicate: #Predicate { $0.parentPath == parentCopy },
            sortBy: [SortDescriptor(\FolderRecord.name)])
        return try modelContext.fetch(fd).map {
            FolderInfo(path: $0.path, name: $0.name, favorite: $0.favorite)
        }
    }
}
