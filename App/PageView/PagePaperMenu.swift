import UIKit
import SketchbookFormat

/// Builds the per-page "Change Paper" menu (P2-12). Selecting a template swaps
/// only the template on the page's current `PaperSpec` (size/orientation kept).
@MainActor
enum PagePaperMenu {
    /// Human-facing names for the selectable templates (`.custom` is import-only,
    /// excluded from the quick menu).
    private static let selectable: [PaperTemplate] = [.blank, .ruled, .grid, .dotted]

    static func menu(current: PaperSpec,
                     choose: @escaping (PaperSpec) -> Void) -> UIMenu {
        let actions = selectable.map { template -> UIAction in
            let title = displayName(template)
            let action = UIAction(title: title,
                                  state: current.template == template ? .on : .off) { _ in
                var spec = current
                spec.template = template
                spec.customRef = nil
                choose(spec)
            }
            return action
        }
        return UIMenu(title: "Change Paper", image: UIImage(systemName: "doc.text"),
                      children: actions)
    }

    private static func displayName(_ template: PaperTemplate) -> String {
        switch template {
        case .blank: return "Blank"
        case .ruled: return "Ruled"
        case .grid: return "Grid"
        case .dotted: return "Dotted"
        case .custom: return "Custom"
        }
    }
}
