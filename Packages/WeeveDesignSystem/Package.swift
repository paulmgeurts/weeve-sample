// swift-tools-version:6.2
import PackageDescription

// Deliberately dependency-free: no domain types, no other Weeve packages.
// Features map domain models onto these components.
let package = Package(
    name: "WeeveDesignSystem",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "WeeveDesignSystem", targets: ["WeeveDesignSystem"])
    ],
    targets: [
        .target(name: "WeeveDesignSystem")
    ]
)
