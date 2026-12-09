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
        .package(url: "https://github.com/CHEN010615/mk-core.git", exact: "0.2.0-rc.2"),
    ],
    targets: [
        .target(
            name: "MKCoreAdapters",
            dependencies: [.product(name: "MKCoreFake", package: "mk-core")]
        ),
        .target(
            name: "MKPages",
            dependencies: ["MKCoreAdapters", .product(name: "MKCoreFake", package: "mk-core")],
            resources: [.process("Resources")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
