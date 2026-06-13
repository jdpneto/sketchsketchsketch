import UIKit
import PencilKit
import SketchCanvas

/// Maps the pure `SketchCanvas` tool model onto concrete PencilKit tools. The
/// app sets `canvasView.tool` directly (no `PKToolPicker`, per the design).
enum ToolApplier {
    /// The native ink type backing each pen style (verified against PencilKit).
    static func inkType(for style: PenStyle) -> PKInkingTool.InkType {
        switch style {
        case .fountain: return .fountainPen
        case .ballpoint: return .pen
        case .pencil: return .pencil
        case .highlighter: return .marker
        }
    }

    /// The `PKTool` for the currently selected tool in `settings`: an inking tool
    /// for a pen (color + width from that pen's config) or an eraser (mode + width).
    static func pkTool(for settings: ToolSettings) -> PKTool {
        switch settings.selected {
        case .pen(let style):
            let config = settings.config(for: style)
            let ink = PKInk(inkType(for: style), color: UIColor(config.color))
            return PKInkingTool(ink: ink, width: CGFloat(config.width))
        case .eraser:
            let eraserType: PKEraserTool.EraserType =
                settings.eraserMode == .pixel ? .bitmap : .vector
            return PKEraserTool(eraserType, width: CGFloat(settings.eraserWidth))
        }
    }
}

extension UIColor {
    /// Build a `UIColor` from the pure model color (sRGB, preserves alpha so the
    /// translucent highlighter renders correctly).
    convenience init(_ c: RGBAColor) {
        self.init(red: CGFloat(c.red), green: CGFloat(c.green),
                  blue: CGFloat(c.blue), alpha: CGFloat(c.alpha))
    }
}

extension RGBAColor {
    /// Read a `UIColor` back into the pure model. Converts through the extended
    /// sRGB component getter so colors chosen in `ColorPicker` round-trip.
    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
    }
}
