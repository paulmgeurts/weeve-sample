// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "WeeveCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "WeeveCore", targets: ["WeeveCore"])
    ],
    targets: [
        .target(name: "WeeveCore"),
        .testTarget(
            name: "WeeveCoreTests",
            dependencies: ["WeeveCore"])
    ]
)
