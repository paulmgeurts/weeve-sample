// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "WeeveKMP",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "WeeveShared", targets: ["WeeveShared"])
    ],
    targets: [
        .binaryTarget(
            name: "WeeveShared",
            path: "Artifacts/WeeveShared.xcframework"),
        .testTarget(
            name: "WeeveSharedInteropTests",
            dependencies: ["WeeveShared"])
    ],
    swiftLanguageModes: [.v6]
)
