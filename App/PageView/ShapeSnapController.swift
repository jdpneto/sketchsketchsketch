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
        pendingTimer = Timer.scheduledTimer(withTimeInterval: holdDelay, repeats: false) {
            [weak self, weak canvas] _ in
            MainActor.assumeIsolated {
                guard let self, let canvas else { return }
                self.attemptSnap(on: canvas, undoManager: undoManager)
            }
        }
    }

    /// Cancels any pending snap (e.g. when the user lifts to a different tool).
    func cancelPending() {
        pendingTimer?.invalidate()
        pendingTimer = nil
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

    /// Applies `newDrawing`, registering one undo that restores `oldDrawing`.
    private func replaceDrawing(on canvas: PKCanvasView, with newDrawing: PKDrawing,
                                undoManager: UndoManager) {
        let oldDrawing = canvas.drawing
        let wasGroupingByEvent = undoManager.groupsByEvent
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        canvas.drawing = newDrawing
        undoManager.registerUndo(withTarget: canvas) { target in
            MainActor.assumeIsolated {
                // Re-register the inverse so redo restores the snapped version.
                let current = target.drawing
                undoManager.registerUndo(withTarget: target) { redoTarget in
                    MainActor.assumeIsolated { redoTarget.drawing = current }
                }
                target.drawing = oldDrawing
            }
        }
        undoManager.setActionName("Snap Shape")
        undoManager.endUndoGrouping()
        undoManager.groupsByEvent = wasGroupingByEvent
    }
}
