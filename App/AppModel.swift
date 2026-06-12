import Foundation
import SwiftData
import SwiftUI
import SketchLibrary
import SketchbookFormat

/// What the sidebar can select.
enum SidebarItem: Hashable {
    case recents
    case favorites
    case trash
    case folder(String)   // relative path; "" = library root
    case tag(String)
}

/// MainActor snapshot of the library for SwiftUI. All reads/mutations go
/// through `store`; views call the async methods and the model re-snapshots.
@MainActor
@Observable
final class AppModel {
    let store: LibraryStore

    var selection: SidebarItem? = .folder("")
    var rootFolders: [FolderInfo] = []
    var allTags: [String] = []
    var damaged: [DamagedPackage] = []

    init() {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = appSupport.appendingPathComponent("SketchSketchSketch", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try! ModelContainer(
            for: NotebookRecord.self, FolderRecord.self,
            configurations: ModelConfiguration(url: root.appendingPathComponent("index.sqlite")))
        store = LibraryStore(rootURL: root, modelContainer: container)
    }

    func start() async {
        try? await store.bootstrap()
        await refreshSidebar()
        damaged = await store.damagedPackages()
    }

    func refreshSidebar() async {
        rootFolders = (try? await store.folders(in: "")) ?? []
        allTags = (try? await store.allTags()) ?? []
    }
}
