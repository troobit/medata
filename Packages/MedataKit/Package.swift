// swift-tools-version: 6.4
import PackageDescription

// The modules and what each may depend on are the table in specs/platform/design.md.
// macOS is the newest release the build host runs, so `swift test` can run there.
let grdb = Target.Dependency.product(name: "GRDB", package: "GRDB.swift")

let package = Package(
    name: "MedataKit",
    platforms: [.iOS("27.3"), .macOS("26.0")],
    products: [
        .library(name: "MedataKit", targets: ["MedataKit"]),
        // What the widgets link: they take the intents without the app's storage.
        .library(name: "Launchers", targets: ["Launchers"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.11.1")
    ],
    targets: [
        .target(name: "Platform", dependencies: [grdb]),
        .target(name: "Tokens"),
        .target(name: "Navigation"),
        .target(name: "Launchers", dependencies: ["Navigation"]),
        .target(name: "WidgetShared"),
        .target(
            name: "MedataKit",
            dependencies: ["Platform", "Tokens", "Navigation", "Launchers", "WidgetShared", grdb]
        ),
        .testTarget(name: "PlatformTests", dependencies: ["Platform", grdb]),
        .testTarget(name: "TokensTests", dependencies: ["Tokens"]),
        .testTarget(name: "NavigationTests", dependencies: ["Navigation"]),
        .testTarget(name: "LaunchersTests", dependencies: ["Launchers"]),
        .testTarget(name: "WidgetSharedTests", dependencies: ["WidgetShared"]),
        .testTarget(name: "MedataKitTests", dependencies: ["MedataKit"])
    ],
    swiftLanguageModes: [.v6]
)
