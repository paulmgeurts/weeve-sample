// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "WeeveKMPBridge",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "WeeveKMPBridge", targets: ["WeeveKMPBridge"])
    ],
    dependencies: [
        .package(path: "../WeeveKMP"),
        .package(path: "../WeeveAI"),
        .package(path: "../WeeveCore")
    ],
    targets: [
        .target(
            name: "WeeveKMPBridge",
            dependencies: [
                .product(name: "WeeveShared", package: "WeeveKMP"),
                .product(name: "WeeveAI", package: "WeeveAI"),
                .product(name: "WeeveCore", package: "WeeveCore")
            ]),
        .testTarget(
            name: "WeeveKMPBridgeTests",
            dependencies: [
                "WeeveKMPBridge",
                .product(name: "WeeveAI", package: "WeeveAI"),
                .product(name: "WeeveCore", package: "WeeveCore")
            ])
    ],
    swiftLanguageModes: [.v6]
)
