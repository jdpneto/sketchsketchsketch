import Foundation
import Combine
import PencilKit
import SketchCanvas

/// App-global tool state for the custom toolbar (§4, P2-02/03/04). Holds the
/// live `ToolSettings`, maps it to a `PKTool`, and persists every change to
/// `tools.json` (debounced) so a user's pens follow them across notebooks.
@MainActor
final class ToolController: ObservableObject {
    @Published private(set) var settings: ToolSettings

    private let settingsURL: URL
    private var saveTask: Task<Void, Never>?
    private let saveDebounce: Duration

    init(settingsURL: URL, saveDebounce: Duration = .milliseconds(400)) {
        self.settingsURL = settingsURL
        self.saveDebounce = saveDebounce
        self.settings = ToolSettingsStore.load(from: settingsURL)
    }

    /// The PencilKit tool for the current selection (recomputed on every change).
    var currentTool: PKTool {
        ToolApplier.pkTool(for: settings)
    }

    // MARK: - Mutations

    func select(_ selection: ToolSelection) {
        guard settings.selected != selection else { return }
        settings.selected = selection
        scheduleSave()
    }

    func updatePen(_ style: PenStyle, color: RGBAColor?, width: Double?) {
        var config = settings.config(for: style)
        if let color { config.color = color }
        if let width { config.width = width }
        settings.setConfig(config, for: style)
        scheduleSave()
    }

    func updateEraser(mode: EraserMode?, width: Double?) {
        if let mode { settings.eraserMode = mode }
        if let width { settings.eraserWidth = width }
        scheduleSave()
    }

    // MARK: - Persistence

    /// Debounced atomic save. `objectWillChange` already fired via `@Published`,
    /// so the toolbar re-renders immediately; the disk write coalesces.
    private func scheduleSave() {
        saveTask?.cancel()
        let settings = settings
        let url = settingsURL
        let debounce = saveDebounce
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            try? ToolSettingsStore.save(settings, to: url)
            _ = self
        }
    }

    /// Writes immediately (e.g. on backgrounding); cancels any pending debounce.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        try? ToolSettingsStore.save(settings, to: settingsURL)
    }
}
