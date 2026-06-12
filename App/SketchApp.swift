import SwiftUI

@main
struct SketchApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(model)
        }
    }
}
