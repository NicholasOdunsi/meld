// swift-tools-version: 6.2
import PackageDescription

// The eval's window onto Waly's real loop. `Sources/OrionAppCore` is a link to the app's own
// sources, so this builds in seconds without the app, Sparkle or SwiftTerm.
let package = Package(
    name: "WalyLoop",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "OrionAppCore", swiftSettings: [.swiftLanguageMode(.v6)]),
        .executableTarget(name: "WalyLoop", dependencies: ["OrionAppCore"], swiftSettings: [.swiftLanguageMode(.v6)]),
    ]
)
