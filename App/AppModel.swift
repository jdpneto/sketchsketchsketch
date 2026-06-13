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
    private(set) var indexStorageFellBack = false
    let root: URL

    var selection: SidebarItem? = .folder("")
    var rootFolders: [FolderInfo] = []
    var allTags: [String] = []
    var damaged: [DamagedPackage] = []
    /// The notebook currently presented full-screen (nil = library showing).
    /// Opening a notebook goes full-screen rather than into the split-view detail,
    /// so the page gets the whole window and the sidebar can't overlap it.
    var openNotebookID: UUID?

    private var started = false

    init() {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = appSupport.appendingPathComponent("SketchSketchSketch", isDirectory: true)
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let indexURL = root.appendingPathComponent("index.sqlite")
        let schema = Schema([NotebookRecord.self, FolderRecord.self])

        func diskContainer() throws -> ModelContainer {
            try ModelContainer(for: schema, configurations: ModelConfiguration(url: indexURL))
        }

        var container: ModelContainer
        do {
            container = try diskContainer()
        } catch {
            // The index is a rebuildable cache; the .sketchbook packages are truth.
            // Drop the corrupt store and start fresh rather than refusing to launch.
            let fm = FileManager.default
            for suffix in ["", "-wal", "-shm"] {
                try? fm.removeItem(at: root.appendingPathComponent("index.sqlite\(suffix)"))
            }
            do {
                container = try diskContainer()
            } catch {
                container = try! ModelContainer(
                    for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                indexStorageFellBack = true
            }
        }
        store = LibraryStore(rootURL: root, modelContainer: container)
    }

    func start() async {
        guard !started else { return }
        started = true
        try? await store.bootstrap()
        await refreshSidebar()
        damaged = await store.damagedPackages()
    }

    func rebuildIndex() async {
        try? await store.rebuildIndex()
        await refreshSidebar()
        damaged = await store.damagedPackages()
    }

    func refreshSidebar() async {
        rootFolders = (try? await store.folders(in: "")) ?? []
        allTags = (try? await store.allTags()) ?? []
    }

    /// App-global tool settings file (`Application Support/SketchSketchSketch/tools.json`).
    /// Pens/eraser follow the user across notebooks (P2-03).
    var toolSettingsURL: URL {
        root.appendingPathComponent("tools.json")
    }
}
