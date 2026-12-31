// swift-tools-version: 6.4

// Everything except interface code. Module rules: specs/platform/design.md, Package modules.

import PackageDescription

let package = Package(
    name: "MedataKit",
    platforms: [.iOS("27.3"), .macOS(.v27)],
    products: [
        .library(name: "Platform", targets: ["Platform"]),
        .library(name: "Records", targets: ["Records"]),
        .library(name: "Tokens", targets: ["Tokens"]),
        .library(name: "Navigation", targets: ["Navigation"]),
        .library(name: "Launchers", targets: ["Launchers"]),
        .library(name: "WidgetShared", targets: ["WidgetShared"]),
        .library(name: "LibreLinkUp", targets: ["LibreLinkUp"]),
        .library(name: "Glucose", targets: ["Glucose"]),
        .library(name: "Dosing", targets: ["Dosing"]),
        .library(name: "Estimation", targets: ["Estimation"]),
        .library(name: "FoodLookup", targets: ["FoodLookup"]),
        .library(name: "RemoteEstimation", targets: ["RemoteEstimation"]),
        .library(name: "Voice", targets: ["Voice"]),
        .library(name: "Training", targets: ["Training"]),
        .library(name: "MedataKit", targets: ["MedataKit"]),
        // For the phone runner and the Mac's tool. The umbrella above leaves it out, so no build of Medata has it.
        .library(name: "PhoneRun", targets: ["PhoneRun"]),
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
        .target(name: "LibreLinkUp", dependencies: ["Platform", "WidgetShared"]),
        // A second process for the request gate's test; no product, so nothing links it.
        .executableTarget(name: "GateClaimHelper", dependencies: ["LibreLinkUp"]),
        .target(
            name: "Glucose",
            dependencies: ["Platform", "Records", "WidgetShared", "LibreLinkUp", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .target(name: "Dosing", dependencies: ["Platform", "Records", .product(name: "GRDB", package: "GRDB.swift")]),
        // Core ML, Core Graphics and ImageIO are system frameworks; no ARKit, so it builds for the Mac.
        // Optimised in a Debug build as well: the live view reads 104 scores a pixel, which takes 2 s without.
        .target(
            name: "Estimation", dependencies: ["Platform", "Records", .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]
        ),
        // The food lookup (specs/lookup). No network: an online source is given to it.
        .target(name: "FoodLookup", dependencies: ["Platform", "Records", "Estimation", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "RemoteEstimation", dependencies: ["Platform", "Estimation", "FoodLookup"]),
        // What can be said, and how a sentence becomes a record (specs/voice). No AppIntents, Speech or SwiftUI.
        .target(name: "Voice", dependencies: ["Platform", "Records", "FoodLookup"], resources: [.process("Requests.json")]),
        // No UIKit and no network: the Mac's `medata` tool links it (training design, Architecture).
        .target(name: "Training", dependencies: ["Platform", "Records", "Estimation", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(
            name: "MedataKit",
            dependencies: [
                "Platform", "Records", "Tokens", "Navigation", "Launchers", "WidgetShared", "LibreLinkUp", "Glucose", "Dosing",
                "Estimation", "FoodLookup", "RemoteEstimation", "Voice", "Training",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .target(name: "PhoneRun", dependencies: ["Platform", "Estimation", "Training"]),
        .testTarget(name: "PlatformTests", dependencies: ["Platform"]),
        .testTarget(name: "RecordsTests", dependencies: ["Records", "Platform"]),
        .testTarget(name: "TokensTests", dependencies: ["Tokens"]),
        .testTarget(name: "NavigationTests", dependencies: ["Navigation"]),
        .testTarget(name: "LaunchersTests", dependencies: ["Launchers", "Navigation"]),
        .testTarget(name: "WidgetSharedTests", dependencies: ["WidgetShared"]),
        .testTarget(name: "LibreLinkUpTests", dependencies: ["LibreLinkUp", "Platform", "WidgetShared", "GateClaimHelper"]),
        .testTarget(name: "GlucoseTests", dependencies: ["Glucose", "MedataKit", "Platform", "Records", "WidgetShared", "LibreLinkUp"]),
        // The golden files are read from the source folder, where a new version's are written.
        .testTarget(name: "DosingTests", dependencies: ["Dosing", "MedataKit", "Platform", "Records"], exclude: ["Golden"]),
        .testTarget(
            name: "EstimationTests", dependencies: ["Estimation", "Platform", "Records", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Fixtures")]
        ),
        // The label check of two test targets; no product, so nothing else links it.
        .target(name: "LabelCheck", dependencies: ["FoodLookup", "Records", "Estimation", "Platform"], path: "Tests/LabelCheck"),
        .testTarget(
            name: "FoodLookupTests",
            dependencies: ["FoodLookup", "LabelCheck", "MedataKit", "Records", "Estimation", "Platform", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "RemoteEstimationTests", dependencies: ["RemoteEstimation", "FoodLookup", "LabelCheck", "Estimation", "Platform"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "VoiceTests", dependencies: ["Voice", "Records", "FoodLookup"]),
        .testTarget(
            name: "TrainingTests",
            dependencies: ["Training", "Estimation", "MedataKit", "Platform", "Records", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(name: "MedataKitTests", dependencies: ["MedataKit"]),
        .testTarget(name: "PhoneRunTests", dependencies: ["PhoneRun", "Platform", "Estimation", "Training"]),
    ],
    swiftLanguageModes: [.v6]
)

// Warnings are errors in every target, the tests included (platform design, Build).
for target in package.targets {
    target.swiftSettings = (target.swiftSettings ?? []) + [.treatAllWarnings(as: .error)]
}
