// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SketchCanvas",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "SketchCanvas", targets: ["SketchCanvas"])],
    targets: [
        .target(name: "SketchCanvas"),
        .testTarget(name: "SketchCanvasTests", dependencies: ["SketchCanvas"]),
    ]
)
