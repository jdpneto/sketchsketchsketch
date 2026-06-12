# sketchsketchsketch

A sketch and notetaking app for iPad with support for Apple Pencil.

## Building

The Xcode project is generated (not committed):

    brew install xcodegen   # once
    xcodegen generate
    open SketchSketchSketch.xcodeproj

Package tests run without the project: `swift test` inside `Packages/SketchbookFormat` and `Packages/SketchLibrary`.

Docs: `docs/BIBLE.md` (requirements), `docs/specs/` (phase designs), `docs/plans/` (implementation plans).
