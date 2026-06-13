import Foundation

/// Pure per-page drawing IO for a `.sketchbook` package directory.
///
/// Reads, writes, creates, and deletes individual `pages/<uuid>.drawing` files
/// using the same path convention as `SketchbookPackage.pageFileURL(for:)`.
/// No UIKit or PencilKit — fully host-testable.
public struct PageDrawingStore: Sendable {
    public let packageURL: URL

    public init(packageURL: URL) {
        self.packageURL = packageURL
    }

    // MARK: - Path helpers (mirrors SketchbookPackage.pageFileURL(for:))

    private var pagesURL: URL {
        packageURL.appendingPathComponent("pages", isDirectory: true)
    }

    private func fileURL(for pageID: UUID) -> URL {
        pagesURL.appendingPathComponent("\(pageID.uuidString).drawing")
    }

    // MARK: - API

    /// Returns the raw drawing data for `pageID`.
    /// Returns `Data()` when the file is absent or empty.
    public func drawingData(for pageID: UUID) throws -> Data {
        let url = fileURL(for: pageID)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return Data()
        }
        let data = try Data(contentsOf: url)
        return data
    }

    /// Atomically writes `data` as the drawing for `pageID`.
    /// Creates the `pages/` directory if it does not yet exist.
    public func writeDrawingData(_ data: Data, for pageID: UUID) throws {
        try ensurePagesDirectory()
        try data.write(to: fileURL(for: pageID), options: .atomic)
    }

    /// Creates an empty (zero-byte) drawing file for `pageID`.
    /// Creates the `pages/` directory if it does not yet exist.
    public func createEmptyPageFile(for pageID: UUID) throws {
        try ensurePagesDirectory()
        try Data().write(to: fileURL(for: pageID), options: .atomic)
    }

    /// Deletes the drawing file for `pageID`.
    /// No-op (does not throw) when the file is already absent.
    public func deletePageFile(for pageID: UUID) throws {
        let url = fileURL(for: pageID)
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as NSError where error.code == NSFileNoSuchFileError {
            // File already absent — treat as no-op.
        }
    }

    // MARK: - Private

    private func ensurePagesDirectory() throws {
        try FileManager.default.createDirectory(
            at: pagesURL,
            withIntermediateDirectories: true
        )
    }
}
