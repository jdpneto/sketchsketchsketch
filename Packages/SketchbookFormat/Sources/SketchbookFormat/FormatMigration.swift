import Foundation

public enum FormatError: Error, Equatable {
    /// Package written by a newer app version; refuse to open (X-11).
    case newerFormat(Int)
    case corruptManifest
}

public enum FormatMigration {
    private struct VersionProbe: Decodable { let formatVersion: Int }

    /// Single entry point for reading any manifest JSON: version-gates,
    /// migrates older versions forward, throws on corrupt data.
    public static func loadManifest(from data: Data) throws -> NotebookManifest {
        let version: Int
        do {
            version = try JSONDecoder().decode(VersionProbe.self, from: data).formatVersion
        } catch {
            throw FormatError.corruptManifest
        }
        guard version <= NotebookManifest.currentFormatVersion else {
            throw FormatError.newerFormat(version)
        }
        // Future migrations transform the JSON here, step by step (v1->v2->...).
        do {
            return try NotebookManifest.decode(from: data)
        } catch {
            throw FormatError.corruptManifest
        }
    }
}
