import UIKit
import PencilKit
import SketchCanvas

/// Hold-to-snap shape assistance (P2-10). After a stroke ends, if the user
/// dwells briefly (`holdDelay`), the just-drawn stroke is fed to `ShapeFitter`.
/// A recognized shape replaces the freehand stroke with an idealized one in the
/// same ink, registered as ONE undo step. Programmatic `drawing` edits don't
/// auto-register and can corrupt the manager (FB7794075), so the swap is wrapped
/// in a manual undo group (spec §6/§7).
@MainActor
final class ShapeSnapController {
    private let fitter: ShapeFitter
    /// Master switch (P2-10). OFF by default: the recognizer is conservative but
    /// still misfires on real handwriting, so it is opt-in via the toolbar control.
    var isEnabled = false
    /// Hold this long after a stroke ends before attempting a snap.
    var holdDelay: TimeInterval = 0.45
    /// How finely we sample the candidate stroke's path, in points.
    private let sampleSpacing: CGFloat = 2

    private var pendingTimer: Timer?

    init(fitter: ShapeFitter = ShapeFitter()) {
        self.fitter = fitter
    }

    /// Call from the page canvas's stroke-end hook. Starts (or restarts) the hold
    /// timer; if no further stroke arrives within `holdDelay`, the last stroke is
    /// snapped. A new stroke before the timer fires cancels the pending snap.
    func handleStrokeEnded(on canvas: PKCanvasView, undoManager: UndoManager) {
        pendingTimer?.invalidate()
        pendingTimer = nil
        guard isEnabled else { return }
        pendingTimer = Timer.scheduledTimer(withTimeInterval: holdDelay, repeats: false) {
            [weak self, weak canvas, weak undoManager] _ in
            MainActor.assumeIsolated {
                guard let self, let canvas, let undoManager else { return }
                self.attemptSnap(on: canvas, undoManager: undoManager)
            }
        }
    }

    private func attemptSnap(on canvas: PKCanvasView, undoManager: UndoManager) {
        pendingTimer = nil
        let drawing = canvas.drawing
        guard let last = drawing.strokes.last else { return }

        let points = sampledPoints(of: last)
        guard let shape = fitter.fit(points: points) else { return }   // low confidence: keep freehand

        let idealized = shape.idealizedPoints()
        guard idealized.count >= 2 else { return }

        let replacement = makeStroke(from: idealized, like: last)
        var newStrokes = drawing.strokes
        newStrokes[newStrokes.count - 1] = replacement
        let newDrawing = PKDrawing(strokes: newStrokes)

        replaceDrawing(on: canvas, with: newDrawing, undoManager: undoManager)
    }

    /// Samples a stroke's path into page-space `CGPoint`s (applying `stroke.transform`).
    private func sampledPoints(of stroke: PKStroke) -> [CGPoint] {
        let path = stroke.path
        let transform = stroke.transform
        guard path.count > 1 else {
            return path.indices.map { path[$0].location.applying(transform) }
        }
        // The parametric domain spans one unit per control point: 0 ... count-1.
        let domain: ClosedRange<CGFloat> = 0...CGFloat(path.count - 1)
        let interpolated = path.interpolatedPoints(in: domain, by: .distance(sampleSpacing))
        return interpolated.map { $0.location.applying(transform) }
    }

    /// Builds an idealized `PKStroke` along `points`, copying the original's ink
    /// and a representative width so the snap looks like the user's pen.
    private func makeStroke(from points: [CGPoint], like template: PKStroke) -> PKStroke {
        // Representative width from the original stroke's first control point.
        let width = template.path.first?.size.width ?? 3
        let now = Date()
        let strokePoints = points.map { pt in
            PKStrokePoint(location: pt,
                          timeOffset: 0,
                          size: CGSize(width: width, height: width),
                          opacity: 1,
                          force: 1,
                          azimuth: 0,
                          altitude: .pi / 2)
        }
        let newPath = PKStrokePath(controlPoints: strokePoints, creationDate: now)
        return PKStroke(ink: template.ink, path: newPath)
    }

    /// Applies `newDrawing`, registering one undo step that restores `oldDrawing`.
    ///
    /// Programmatic `drawing` edits don't auto-register and can corrupt the
    /// manager (FB7794075), so the *initial* swap is wrapped in a manual undo
    /// group with `groupsByEvent` disabled (spec §6/§7). The recursive
    /// re-registrations happen inside the undo/redo handler, which `UndoManager`
    /// already groups automatically — so we must NOT touch `groupsByEvent` there.
    private func replaceDrawing(on canvas: PKCanvasView, with newDrawing: PKDrawing,
                                undoManager: UndoManager) {
        let oldDrawing = canvas.drawing
        let wasGroupingByEvent = undoManager.groupsByEvent
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        applyDrawing(newDrawing, to: canvas, previous: oldDrawing, undoManager: undoManager)
        undoManager.endUndoGrouping()
        undoManager.groupsByEvent = wasGroupingByEvent
    }

    /// Sets `drawing` on `canvas` and registers a symmetric, *recursive* inverse:
    /// the registered handler re-applies `previous` and, by swapping the
    /// arguments, registers the inverse-of-the-inverse on every invocation. This
    /// makes the snap toggle freehand↔snapped indefinitely across undo/redo,
    /// rather than surviving only a single round trip.
    private func applyDrawing(_ drawing: PKDrawing, to canvas: PKCanvasView,
                              previous: PKDrawing, undoManager: UndoManager) {
        canvas.drawing = drawing
        undoManager.registerUndo(withTarget: canvas) { [weak self, weak undoManager] target in
            MainActor.assumeIsolated {
                guard let self, let undoManager else { return }
                // Re-applying `previous` here registers (as the inverse) the swap
                // that restores `drawing` again — recursively, forever.
                self.applyDrawing(previous, to: target, previous: drawing, undoManager: undoManager)
            }
        }
        undoManager.setActionName("Snap Shape")
    }
}
