import Foundation
import SketchbookFormat

public struct NotebookInfo: Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var folderPath: String
    public var tags: [String]
    public var favorite: Bool
    public var cover: String
    public var modifiedAt: Date
    public var lastOpenedAt: Date?

    public init(id: UUID, title: String, folderPath: String, tags: [String],
                favorite: Bool, cover: String, modifiedAt: Date, lastOpenedAt: Date?) {
        self.id = id
        self.title = title
        self.folderPath = folderPath
        self.tags = tags
        self.favorite = favorite
        self.cover = cover
        self.modifiedAt = modifiedAt
        self.lastOpenedAt = lastOpenedAt
    }
}

public struct FolderInfo: Identifiable, Equatable, Sendable {
    public var path: String
    public var name: String
    public var favorite: Bool
    public var id: String { path }

    public init(path: String, name: String, favorite: Bool) {
        self.path = path
        self.name = name
        self.favorite = favorite
    }
}

/// Sidecar metadata for a library folder (`.folder.json`).
public struct FolderMetadata: Codable, Sendable {
    public var favorite: Bool
    public var createdAt: Date
    public init(favorite: Bool = false, createdAt: Date = Date()) {
        self.favorite = favorite
        self.createdAt = createdAt
    }
}

public enum LibraryJSON {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}

public enum LibraryError: Error, Equatable {
    case folderNotFound(String)
    case notebookNotFound(UUID)
    case invalidName(String)
}
