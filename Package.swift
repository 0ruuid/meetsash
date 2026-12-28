// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sash",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure layout logic: no AppKit, no Accessibility. Everything here is unit tested.
        .target(name: "SashCore"),
        // The menu-bar app and window engine.
        .executableTarget(name: "Sash", dependencies: ["SashCore"], resources: [.process("Resources")]),
        // The command line tool. Talks to the running app over a private Unix socket.
        .executableTarget(name: "sashctl", dependencies: ["SashCore"]),
        .testTarget(name: "SashCoreTests", dependencies: ["SashCore"]),
    ],
    swiftLanguageModes: [.v5]
)
