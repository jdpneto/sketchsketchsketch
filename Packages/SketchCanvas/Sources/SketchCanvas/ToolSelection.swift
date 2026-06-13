import Foundation

/// The currently-active tool: a pen of a given style, or the eraser.
/// Persisted inside `ToolSettings` so the last-used tool survives across launches
/// and an eraser detour (spec §5).
public enum ToolSelection: Codable, Equatable, Sendable {
    case pen(PenStyle)
    case eraser
}
