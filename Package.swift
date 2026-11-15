// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeOrb",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ClaudeOrb", targets: ["ClaudeOrb"]),
    ],
    targets: [
        // Everything testable: the renderer, the look constants and the window
        // placement maths. The app target is a thin AppKit shell around it.
        .target(name: "OrbKit"),
        .executableTarget(name: "ClaudeOrb", dependencies: ["OrbKit"]),
        // Writes one offscreen frame as a PNG, for comparing look changes:
        // `swift run OrbSnapshot docs/look/orb.png 0 720`.
        .executableTarget(name: "OrbSnapshot", dependencies: ["OrbKit"]),
        // Uses swift-testing. With Command Line Tools only, run it through
        // scripts/test.sh, which adds the framework search path it needs.
        .testTarget(name: "OrbKitTests", dependencies: ["OrbKit"]),
    ],
    swiftLanguageModes: [.v5]
)
