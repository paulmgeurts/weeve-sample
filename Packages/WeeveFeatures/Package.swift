// swift-tools-version:6.2
import PackageDescription

// One package, one target per feature. Feature targets never depend on each
// other — cross-feature flows compose in the app target. Promote a target to
// its own package when it grows enough to need it.
let package = Package(
    name: "WeeveFeatures",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "CaptureFeature", targets: ["CaptureFeature"]),
        .library(name: "TranscriptsFeature", targets: ["TranscriptsFeature"])
    ],
    dependencies: [
        .package(path: "../WeeveCore"),
        .package(path: "../WeeveAI"),
        .package(path: "../WeeveDesignSystem"),
        .package(path: "../WeeveKMPBridge")
    ],
    targets: [
        .target(
            name: "CaptureFeature",
            dependencies: ["WeeveCore", "WeeveAI", "WeeveDesignSystem", "WeeveKMPBridge"]),
        .testTarget(
            name: "CaptureFeatureTests",
            dependencies: ["CaptureFeature"]),
        .target(
            name: "TranscriptsFeature",
            dependencies: ["WeeveCore", "WeeveAI", "WeeveDesignSystem"]),
        .testTarget(
            name: "TranscriptsFeatureTests",
            dependencies: ["TranscriptsFeature"])
    ]
)
