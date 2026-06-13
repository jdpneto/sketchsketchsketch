import UIKit

/// Bridges `UIPencilInteraction` to the toolbar. Reads the user's SYSTEM
/// preferences (`preferredTapAction`, `preferredSqueezeAction`) and forwards the
/// resolved action so callers can map it to an app behavior (P2-06). Owns no
/// policy itself — `NotebookViewController` decides what each action does.
@MainActor
final class PencilInteractionController: NSObject, UIPencilInteractionDelegate {
    /// Resolved from `UIPencilInteraction.preferredTapAction` on double-tap.
    var onDoubleTap: (UIPencilPreferredAction) -> Void = { _ in }
    /// Resolved from `UIPencilInteraction.preferredSqueezeAction` (iOS 17.5+).
    var onSqueeze: (UIPencilPreferredAction) -> Void = { _ in }

    let interaction = UIPencilInteraction()

    override init() {
        super.init()
        interaction.delegate = self
    }

    /// Attaches the interaction to a view (typically the notebook host view).
    func install(on view: UIView) {
        view.addInteraction(interaction)
    }

    // MARK: - UIPencilInteractionDelegate

    /// Modern (iOS 17.5+) double-tap callback. Carries the system action directly.
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveTap tap: UIPencilInteraction.Tap) {
        onDoubleTap(UIPencilInteraction.preferredTapAction)
    }

    /// Pencil Pro squeeze (iOS 17.5+).
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        onSqueeze(UIPencilInteraction.preferredSqueezeAction)
    }

    /// Legacy double-tap callback (pre-17.5 SDKs / older hardware). Deprecated but
    /// still delivered; kept so the gesture works everywhere the app runs.
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        onDoubleTap(UIPencilInteraction.preferredTapAction)
    }
}
