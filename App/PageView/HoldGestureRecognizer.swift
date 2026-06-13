import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Fires once when a single touch stays within `movementTolerance` of a *moving*
/// anchor for `holdDuration` — i.e. the user pauses the pencil.
///
/// `UILongPressGestureRecognizer` measures stillness from the initial touchdown, so
/// it fails the moment a stroke moves away from where it started. The "hold stroke
/// to snap" gesture (P2-10, BIBLE) needs the opposite: detect a pause at the *end*
/// of a freely drawn stroke. This recognizer re-anchors whenever the touch moves
/// beyond tolerance and restarts its dwell timer, so it only fires after the touch
/// has come to rest — wherever that happens along the path.
///
/// It observes rather than captures: `cancelsTouchesInView` is false and it asks to
/// recognize simultaneously with PencilKit's drawing gestures, so arming a snap
/// never interrupts the live stroke.
final class HoldGestureRecognizer: UIGestureRecognizer {
    var holdDuration: TimeInterval = 0.5
    var movementTolerance: CGFloat = 14

    private var anchor: CGPoint = .zero
    private var timer: Timer?
    private weak var trackedTouch: UITouch?
    private var didFire = false

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard trackedTouch == nil, let touch = touches.first else { return }
        trackedTouch = touch
        anchor = touch.location(in: view)
        didFire = false
        armTimer()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch), !didFire else { return }
        let location = touch.location(in: view)
        if hypot(location.x - anchor.x, location.y - anchor.y) > movementTolerance {
            anchor = location          // moved: re-anchor and restart the dwell
            armTimer()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        finish()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        finish()
    }

    private func armTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: holdDuration, repeats: false) { [weak self] _ in
            guard let self, !self.didFire, self.trackedTouch != nil else { return }
            self.didFire = true
            // `.began` delivers the action exactly once; the handler reads `.began`
            // to arm the snap. The touch is still down, so the snap is applied when
            // the stroke commits (lift), not here.
            self.state = .began
        }
    }

    private func finish() {
        timer?.invalidate()
        timer = nil
        let fired = didFire
        trackedTouch = nil
        // A recognizer that began must end; one that never fired simply fails.
        state = fired ? .ended : .failed
    }

    override func reset() {
        super.reset()
        timer?.invalidate()
        timer = nil
        trackedTouch = nil
        didFire = false
    }
}

extension HoldGestureRecognizer: UIGestureRecognizerDelegate {
    /// Coexist with PencilKit's own drawing/scroll recognizers — we only watch.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
