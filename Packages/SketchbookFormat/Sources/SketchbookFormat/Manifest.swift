import Foundation
import CoreGraphics

public enum PaperTemplate: String, Codable, Sendable, CaseIterable {
    case blank, ruled, grid, dotted, custom
}

public enum PageSize: String, Codable, Sendable, CaseIterable {
    case a4, letter
    public var pointSize: CGSize {
        switch self {
        case .a4: CGSize(width: 595, height: 842)
        case .letter: CGSize(width: 612, height: 792)
        }
    }
}

public enum PageOrientation: String, Codable, Sendable, CaseIterable {
    case portrait, landscape
}

public struct PaperSpec: Codable, Equatable, Sendable {
    public var template: PaperTemplate
    public var customRef: String?
    public var size: PageSize
    public var orientation: PageOrientation

    public init(template: PaperTemplate, customRef: String? = nil,
                size: PageSize, orientation: PageOrientation) {
        self.template = template
        self.customRef = customRef
        self.size = size
        self.orientation = orientation
    }

    /// Page size in points with orientation applied.
    public var renderSize: CGSize {
        let s = size.pointSize
        return orientation == .portrait ? s : CGSize(width: s.height, height: s.width)
    }
}

public struct NotebookManifest: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public struct PageEntry: Codable, Equatable, Sendable {
        public var id: UUID
        public var paperOverride: PaperSpec?
        public init(id: UUID = UUID(), paperOverride: PaperSpec? = nil) {
            self.id = id
            self.paperOverride = paperOverride
        }
    }

    public var formatVersion: Int
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var lastOpenedAt: Date?
    public var tags: [String]
    public var favorite: Bool
    public var cover: String
    public var paper: PaperSpec
    public var pages: [PageEntry]

    public static func new(title: String, paper: PaperSpec, cover: String,
                           now: Date = Date()) -> NotebookManifest {
        NotebookManifest(formatVersion: currentFormatVersion, id: UUID(), title: title,
                         createdAt: now, modifiedAt: now, lastOpenedAt: nil,
                         tags: [], favorite: false, cover: cover, paper: paper,
                         pages: [PageEntry()])
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(from data: Data) throws -> NotebookManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(NotebookManifest.self, from: data)
    }
}
