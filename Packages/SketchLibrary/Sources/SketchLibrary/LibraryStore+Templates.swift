import Foundation
import SketchbookFormat

public struct TemplateInfo: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var fileName: String   // "<uuid>.<ext>" inside Templates/

    public init(id: UUID, name: String, fileName: String) {
        self.id = id
        self.name = name
        self.fileName = fileName
    }
}

extension LibraryStore {
    private var templatesIndexURL: URL {
        templatesURL.appendingPathComponent("templates.json")
    }

    public func templates() throws -> [TemplateInfo] {
        guard let data = try? Data(contentsOf: templatesIndexURL) else { return [] }
        return try LibraryJSON.decode([TemplateInfo].self, from: data)
    }

    /// Copies an image/PDF the user picked into Templates/ (P1-10).
    public func importTemplate(from sourceURL: URL, named name: String) throws -> TemplateInfo {
        let id = UUID()
        let fileName = "\(id.uuidString).\(sourceURL.pathExtension.lowercased())"
        try FileManager.default.copyItem(at: sourceURL,
                                         to: templatesURL.appendingPathComponent(fileName))
        var all = try templates()
        let info = TemplateInfo(id: id, name: name, fileName: fileName)
        all.append(info)
        try LibraryJSON.encode(all).write(to: templatesIndexURL, options: .atomic)
        return info
    }

    public func deleteTemplate(id: UUID) throws {
        var all = try templates()
        guard let idx = all.firstIndex(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(
            at: templatesURL.appendingPathComponent(all[idx].fileName))
        all.remove(at: idx)
        try LibraryJSON.encode(all).write(to: templatesIndexURL, options: .atomic)
    }

    public func templateFileURL(_ info: TemplateInfo) -> URL {
        templatesURL.appendingPathComponent(info.fileName)
    }

    /// Notebook creation with a custom paper template: the template file is
    /// copied into the package's assets/ and referenced relatively.
    public func createNotebook(titled title: String, in folderPath: String, paper: PaperSpec,
                               cover: String, customTemplate templateID: UUID?) throws -> NotebookInfo {
        var nb = try createNotebook(titled: title, in: folderPath, paper: paper, cover: cover)
        guard let templateID,
              let template = try templates().first(where: { $0.id == templateID }) else { return nb }
        let pkgURL = packageURL(id: nb.id, folderPath: folderPath)
        var pkg = try SketchbookPackage.open(at: pkgURL)
        let assetName = "paper-\(template.fileName)"
        try FileManager.default.copyItem(at: templateFileURL(template),
                                         to: pkg.assetsURL.appendingPathComponent(assetName))
        pkg.manifest.paper.template = .custom
        pkg.manifest.paper.customRef = "assets/\(assetName)"
        try pkg.writeManifest(touch: false)
        nb.title = pkg.manifest.title
        return nb
    }
}
