import Foundation

/// Pure (Foundation + CoreGraphics) algorithmic core for the Phase 2 canvas:
/// tool model, color model, and the custom shape fitter. No PencilKit/UIKit so
/// it runs under `swift test` on the host Mac.
public enum SketchCanvas {
    /// Bumped when the on-disk `tools.json` shape changes. Phase 2 ships `1`.
    public static let toolSettingsVersion = 1
}
