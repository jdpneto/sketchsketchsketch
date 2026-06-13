import UIKit
import PencilKit
import SketchCanvas

/// Hold-to-snap shape assistance (P2-10). The controller arms a snap when the
/// user pauses the pencil (`HoldGestureRecognizer`) and calls `snapLastStroke`
/// once that stroke commits. A recognized shape replaces the freehand stroke with
/// an idealized, crisply re-stroked one in the same ink, registered as ONE undo
/// step. Programmatic `drawing` edits don't auto-register and can corrupt the
/// manager (FB7794075), so the swap is wrapped in a manual undo group (spec §6/§7).
@MainActor
final class ShapeSnapController {
    private let fitter: ShapeFitter
    /// Master switch (P2-10). OFF by default: the assist is opt-in via the toolbar.
    var isEnabled = false
    /// How finely we sample the candidate stroke's path, in points.
    private let sampleSpacing: CGFloat = 2

    init(fitter: ShapeFitter = ShapeFitter()) {
        self.fitter = fitter
    }

    /// Attempts to replace the canvas's most recent stroke with a recognized shape.
    /// Returns true if a shape was recognized and snapped. Called when a stroke ends
    /// *after* the user held the pencil to arm the snap, so the trigger is always a
    /// deliberate pause — never an incidental one.
    @discardableResult
    func snapLastStroke(on canvas: PKCanvasView, undoManager: UndoManager) -> Bool {
        guard isEnabled else { return false }
        let drawing = canvas.drawing
        guard let last = drawing.strokes.last else { return false }

        let points = sampledPoints(of: last)
        guard let shape = fitter.fit(points: points) else { return false }   // low confidence: keep freehand

        let idealized = shape.strokePolyline()
        guard idealized.count >= 2 else { return false }

        let replacement = makeStroke(from: idealized, like: last)
        var newStrokes = drawing.strokes
        newStrokes[newStrokes.count - 1] = replacement
        let newDrawing = PKDrawing(strokes: newStrokes)

        replaceDrawing(on: canvas, with: newDrawing, undoManager: undoManager)
        return true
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
