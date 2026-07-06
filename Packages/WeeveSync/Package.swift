// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "WeeveSync",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "WeeveSync", targets: ["WeeveSync"])
    ],
    dependencies: [
        .package(path: "../WeeveCore")
    ],
    targets: [
        .target(
            name: "WeeveSync",
            dependencies: ["WeeveCore"]),
        .testTarget(
            name: "WeeveSyncTests",
            dependencies: ["WeeveSync"])
    ]
)
