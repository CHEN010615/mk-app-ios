// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MineKnowledgeAppModules",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS("27.0")],
    products: [
        .library(name: "MKRealCoreAdapters", targets: ["MKRealCoreAdapters"]),
        .library(name: "MKRealPages", targets: ["MKRealPages"]),
        .library(name: "MKCoreAdapters", targets: ["MKCoreAdapters"]),
        .library(name: "MKPages", targets: ["MKPages"]),
    ],
    dependencies: [
        .package(url: "https://github.com/CHEN010615/mk-core.git", exact: "0.3.0"),
    ],
    targets: [
        // The products share Swift bindings but provide mutually exclusive native libraries.
        // Relative links in Real/ let SwiftPM build the same sources with separate dependencies.
        .target(
            name: "MKRealCoreAdapters",
            dependencies: [.product(name: "MKCore", package: "mk-core")],
            path: "Real/MKRealCoreAdapters",
            resources: [.process("Resources")]
        ),
        .target(
            name: "MKRealPages",
            dependencies: ["MKRealCoreAdapters", .product(name: "MKCore", package: "mk-core")],
            path: "Real/MKRealPages",
            resources: [.process("Resources")],
            swiftSettings: [.define("MK_REAL_CORE")]
        ),
        .target(
            name: "MKCoreAdapters",
            dependencies: [.product(name: "MKCoreFake", package: "mk-core")],
            resources: [.process("Resources")]
        ),
        .target(
            name: "MKPages",
            dependencies: ["MKCoreAdapters", .product(name: "MKCoreFake", package: "mk-core")],
            resources: [.process("Resources")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
