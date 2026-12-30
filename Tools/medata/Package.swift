// swift-tools-version: 6.4

// The Mac's command-line tool for everything that runs the estimator or reads a capture
// (specs/training/design.md, The `medata` tool). The commands are in the library, so tests reach them.

import PackageDescription

let package = Package(
    name: "medata",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "MedataTools", targets: ["MedataTools"]),
        .executable(name: "medata", targets: ["medata"]),
    ],
    dependencies: [
        .package(path: "../../Packages/MedataKit"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
    ],
    targets: [
        .target(
            name: "MedataTools",
            dependencies: [
                .product(name: "Estimation", package: "MedataKit"),
                .product(name: "PhoneRun", package: "MedataKit"),
                .product(name: "Platform", package: "MedataKit"),
                .product(name: "Records", package: "MedataKit"),
                .product(name: "RemoteEstimation", package: "MedataKit"),
                .product(name: "Training", package: "MedataKit"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .executableTarget(name: "medata", dependencies: ["MedataTools"]),
        .testTarget(
            name: "MedataToolsTests",
            dependencies: [
                "MedataTools",
                .product(name: "Estimation", package: "MedataKit"),
                .product(name: "MedataKit", package: "MedataKit"),
                .product(name: "PhoneRun", package: "MedataKit"),
                .product(name: "Platform", package: "MedataKit"),
                .product(name: "Records", package: "MedataKit"),
                .product(name: "RemoteEstimation", package: "MedataKit"),
                .product(name: "Training", package: "MedataKit"),
                .product(name: "Voice", package: "MedataKit"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

// Warnings are errors in every target, the tests included, as in MedataKit.
for target in package.targets {
    target.swiftSettings = (target.swiftSettings ?? []) + [.treatAllWarnings(as: .error)]
}
