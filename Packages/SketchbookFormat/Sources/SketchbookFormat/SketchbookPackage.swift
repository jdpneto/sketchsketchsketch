import Foundation

/// Reads/writes a `.sketchbook` file package directory:
///   manifest.json, pages/<uuid>.drawing, assets/
public struct SketchbookPackage: Sendable {
    public static let fileExtension = "sketchbook"

    public let url: URL
    public var manifest: NotebookManifest

    public init(url: URL, manifest: NotebookManifest) {
        self.url = url
        self.manifest = manifest
    }

    public var manifestURL: URL { url.appendingPathComponent("manifest.json") }
    public var pagesURL: URL { url.appendingPathComponent("pages", isDirectory: true) }
    public var assetsURL: URL { url.appendingPathComponent("assets", isDirectory: true) }

    /// Creates `<UUID>.sketchbook` inside `directory` with one empty page.
    public static func create(in directory: URL, title: String, paper: PaperSpec,
                              cover: String, now: Date = Date()) throws -> SketchbookPackage {
        let manifest = NotebookManifest.new(title: title, paper: paper, cover: cover, now: now)
        let url = directory.appendingPathComponent(
            "\(manifest.id.uuidString).\(fileExtension)", isDirectory: true)
        var succeeded = false
        defer { if !succeeded { try? FileManager.default.removeItem(at: url) } }
        var pkg = SketchbookPackage(url: url, manifest: manifest)
        let fm = FileManager.default
        try fm.createDirectory(at: pkg.pagesURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: pkg.assetsURL, withIntermediateDirectories: true)
        try Data().write(to: pkg.pageFileURL(for: manifest.pages[0].id))
        try pkg.writeManifest(touch: false)
        succeeded = true
        return pkg
    }

    public static func open(at url: URL) throws -> SketchbookPackage {
        let manifestURL = url.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL) else {
            throw FormatError.corruptManifest
        }
        return SketchbookPackage(url: url, manifest: try FormatMigration.loadManifest(from: data))
    }

    public func pageFileURL(for pageID: UUID) -> URL {
        pagesURL.appendingPathComponent("\(pageID.uuidString).drawing")
    }

    /// Atomic manifest write; bumps modifiedAt unless `touch` is false.
    public mutating func writeManifest(touch: Bool = true, now: Date = Date()) throws {
        if touch { manifest.modifiedAt = now }
        try manifest.encoded().write(to: manifestURL, options: .atomic)
    }
}
