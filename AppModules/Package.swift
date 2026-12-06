// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MineKnowledgeAppModules",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS("27.0")],
    products: [
        .library(name: "MKCoreAdapters", targets: ["MKCoreAdapters"]),
        .library(name: "MKPages", targets: ["MKPages"]),
    ],
    dependencies: [
        .package(path: "../Vendor/MKCoreFake"),
    ],
    targets: [
        .target(
            name: "MKCoreAdapters",
            dependencies: [.product(name: "MKCoreFake", package: "MKCoreFake")]
        ),
        .target(name: "MKPages", resources: [.process("Resources")]),
    ],
    swiftLanguageModes: [.v6]
)
