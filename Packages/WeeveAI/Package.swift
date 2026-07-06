// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "WeeveAI",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "WeeveAI", targets: ["WeeveAI"])
    ],
    dependencies: [
        .package(path: "../WeeveCore")
    ],
    targets: [
        .target(
            name: "WeeveAI",
            dependencies: ["WeeveCore"],
            resources: [.process("Prompts")]),
        .testTarget(
            name: "WeeveAITests",
            dependencies: ["WeeveAI"])
    ]
)
