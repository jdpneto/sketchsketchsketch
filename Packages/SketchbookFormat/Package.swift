// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SketchbookFormat",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "SketchbookFormat", targets: ["SketchbookFormat"])],
    targets: [
        .target(name: "SketchbookFormat"),
        .testTarget(name: "SketchbookFormatTests", dependencies: ["SketchbookFormat"]),
    ]
)
