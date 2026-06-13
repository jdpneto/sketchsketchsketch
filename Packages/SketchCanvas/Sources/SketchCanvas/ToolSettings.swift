import Foundation

/// App-global tool model (spec §4). Per-pen color/width are explicit fields
/// (not a `[PenStyle: PenConfig]` dictionary) so the persisted JSON is flat and
/// stable. Includes the eraser state and the last-selected tool.
public struct ToolSettings: Codable, Equatable, Sendable {
    public struct PenConfig: Codable, Equatable, Sendable {
        public var color: RGBAColor
        public var width: Double
        public init(color: RGBAColor, width: Double) {
            self.color = color
            self.width = width
        }
    }

    public var fountain: PenConfig
    public var ballpoint: PenConfig
    public var pencil: PenConfig
    public var highlighter: PenConfig
    public var eraserMode: EraserMode
    public var eraserWidth: Double
    public var selected: ToolSelection

    public init(fountain: PenConfig, ballpoint: PenConfig, pencil: PenConfig,
                highlighter: PenConfig, eraserMode: EraserMode, eraserWidth: Double,
                selected: ToolSelection) {
        self.fountain = fountain
        self.ballpoint = ballpoint
        self.pencil = pencil
        self.highlighter = highlighter
        self.eraserMode = eraserMode
        self.eraserWidth = eraserWidth
        self.selected = selected
    }

    /// Each pen seeded from its `PenStyle` defaults; eraser whole-stroke at width 20;
    /// fountain pen selected.
    public static var defaults: ToolSettings {
        func config(_ style: PenStyle) -> PenConfig {
            PenConfig(color: style.defaultColor, width: style.defaultWidth)
        }
        return ToolSettings(
            fountain: config(.fountain),
            ballpoint: config(.ballpoint),
            pencil: config(.pencil),
            highlighter: config(.highlighter),
            eraserMode: .stroke,
            eraserWidth: 20,
            selected: .pen(.fountain))
    }

    public func config(for style: PenStyle) -> PenConfig {
        switch style {
        case .fountain: return fountain
        case .ballpoint: return ballpoint
        case .pencil: return pencil
        case .highlighter: return highlighter
        }
    }

    public mutating func setConfig(_ config: PenConfig, for style: PenStyle) {
        switch style {
        case .fountain: fountain = config
        case .ballpoint: ballpoint = config
        case .pencil: pencil = config
        case .highlighter: highlighter = config
        }
    }
}
