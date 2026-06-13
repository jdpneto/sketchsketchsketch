import Foundation

/// Whole-stroke vs. pixel erasing (P2-04). Maps to PKEraserTool's
/// `.vector` / `.bitmap` at the glue layer (Task 18).
public enum EraserMode: String, Codable, CaseIterable, Sendable {
    case stroke, pixel
}
