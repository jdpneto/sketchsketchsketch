import Foundation

/// The four named pens (P2-02). Each maps to a native PencilKit ink type at the
/// glue layer (Task 18: fountain → .fountainPen, ballpoint → .pen,
/// pencil → .pencil, highlighter → .marker).
public enum PenStyle: String, Codable, CaseIterable, Sendable {
    case fountain, ballpoint, pencil, highlighter

    /// Default stroke width in points.
    public var defaultWidth: Double {
        switch self {
        case .fountain: 3
        case .ballpoint: 2
        case .pencil: 3
        case .highlighter: 18
        }
    }

    /// Default ink color. Pens are opaque black; the highlighter is translucent yellow.
    public var defaultColor: RGBAColor {
        switch self {
        case .fountain, .ballpoint, .pencil: .black
        case .highlighter: RGBAColor(red: 1, green: 0.9, blue: 0, alpha: 0.3)
        }
    }

    /// Whether this style defaults to translucent ink (true only for the highlighter).
    public var defaultsToTranslucent: Bool {
        self == .highlighter
    }
}
