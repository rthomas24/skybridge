// swift-tools-version: 6.0
import PackageDescription

// Skybridge: a shared workspace for a person and a screen-driven agent.
//
// Layout
//   SkybridgeCore        Domain model, protocols and safety rules. No UI. Portable in spirit:
//                        everything OS-specific lives behind a protocol.
//   SkybridgeMap         Map view: discovery, task grouping, thumbnails, capture modes.
//   SkybridgeLenses      Compare view: readable excerpts with source, location, capture time.
//   SkybridgeNavigation  Work view: callsign activation, status strip, plan card.
//   Skybridge            The app shell that hosts the three views.
//
// Feature targets depend only on SkybridgeCore, never on each other.
let package = Package(
    name: "Skybridge",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SkybridgeCore", targets: ["SkybridgeCore"]),
        .executable(name: "Skybridge", targets: ["Skybridge"]),
    ],
    dependencies: [
        // One-click updates. Pinned: raise it on purpose, after reading the release notes.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        .target(name: "SkybridgeCore"),
        .target(name: "SkybridgeMap", dependencies: ["SkybridgeCore"]),
        .target(name: "SkybridgeLenses", dependencies: ["SkybridgeCore"]),
        .target(name: "SkybridgeNavigation", dependencies: ["SkybridgeCore"]),
        .executableTarget(
            name: "Skybridge",
            dependencies: [
                "SkybridgeCore", "SkybridgeMap", "SkybridgeLenses", "SkybridgeNavigation",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            // Inside the app bundle, Sparkle sits in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "SkybridgeIntegrationTests", dependencies: [
            "Skybridge", "SkybridgeMap", "SkybridgeNavigation", "SkybridgeLenses", "SkybridgeCore"
        ]),
        .testTarget(name: "SkybridgeCoreTests", dependencies: ["SkybridgeCore"]),
        .testTarget(name: "SkybridgeMapTests", dependencies: ["SkybridgeMap"]),
        .testTarget(name: "SkybridgeLensesTests", dependencies: ["SkybridgeLenses"]),
        .testTarget(name: "SkybridgeNavigationTests", dependencies: ["SkybridgeNavigation"]),
    ],
    swiftLanguageModes: [.v5]
)
