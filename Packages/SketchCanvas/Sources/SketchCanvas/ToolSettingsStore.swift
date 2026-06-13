import Foundation

/// Loads/saves `ToolSettings` from a URL. Loading is total — any missing or
/// corrupt file yields `.defaults` so the app never launches without tools.
/// Saving is atomic, pretty-printed JSON (the app's `tools.json`, Task 19).
public enum ToolSettingsStore {
    public static func load(from url: URL) -> ToolSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(ToolSettings.self, from: data)
        else { return .defaults }
        return settings
    }

    public static func save(_ settings: ToolSettings, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}
