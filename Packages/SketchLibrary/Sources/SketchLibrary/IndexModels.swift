import Foundation
import SwiftData

@Model
public final class NotebookRecord {
    @Attribute(.unique) public var id: UUID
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

@Model
public final class FolderRecord {
    @Attribute(.unique) public var path: String
    public var name: String
    public var parentPath: String
    public var favorite: Bool

    public init(path: String, favorite: Bool) {
        self.path = path
        self.name = (path as NSString).lastPathComponent
        self.parentPath = (path as NSString).deletingLastPathComponent
        self.favorite = favorite
    }
}
