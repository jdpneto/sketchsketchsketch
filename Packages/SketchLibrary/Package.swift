// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SketchLibrary",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "SketchLibrary", targets: ["SketchLibrary"])],
    dependencies: [.package(path: "../SketchbookFormat")],
    targets: [
        .target(name: "SketchLibrary", dependencies: ["SketchbookFormat"]),
        .testTarget(name: "SketchLibraryTests", dependencies: ["SketchLibrary"]),
    ]
)
