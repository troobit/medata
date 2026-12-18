// swift-tools-version: 6.4

// Everything except interface code. Module rules: specs/platform/design.md, Package modules.

import PackageDescription

let package = Package(
    name: "MedataKit",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "Platform", targets: ["Platform"]),
        .library(name: "Records", targets: ["Records"]),
        .library(name: "Tokens", targets: ["Tokens"]),
        .library(name: "Navigation", targets: ["Navigation"]),
        .library(name: "Launchers", targets: ["Launchers"]),
        .library(name: "WidgetShared", targets: ["WidgetShared"]),
        .library(name: "MedataKit", targets: ["MedataKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
    ],
    targets: [
        .target(name: "Platform", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "Records", dependencies: ["Platform", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "Tokens"),
        .target(name: "Navigation"),
        .target(name: "Launchers", dependencies: ["Navigation"]),
        .target(name: "WidgetShared"),
        .target(
            name: "MedataKit",
            dependencies: [
                "Platform", "Records", "Tokens", "Navigation", "Launchers", "WidgetShared",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(name: "PlatformTests", dependencies: ["Platform"]),
        .testTarget(name: "RecordsTests", dependencies: ["Records", "Platform"]),
        .testTarget(name: "TokensTests", dependencies: ["Tokens"]),
        .testTarget(name: "NavigationTests", dependencies: ["Navigation"]),
        .testTarget(name: "LaunchersTests", dependencies: ["Launchers", "Navigation"]),
        .testTarget(name: "WidgetSharedTests", dependencies: ["WidgetShared"]),
        .testTarget(name: "MedataKitTests", dependencies: ["MedataKit"]),
    ],
    swiftLanguageModes: [.v6]
)
