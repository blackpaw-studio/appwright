// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EditRunKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "EditRunKit", targets: ["EditRunKit"])],
    dependencies: [
        // DEV ONLY: local agentkit-swift checkout (AgentKitUI branch) until the tag lands. Absolute so it resolves from any worktree.
        .package(path: "/Users/evan/.leo/agents/agentkit-swift"),
    ],
    targets: [
        // Guest-side crash capture, plain C so LiveProcess and the macOS probe tests share it.
        .target(name: "GuestCapture"),
        // -O2 so the probe's frameless leaf is what a release guest looks like (no frame record to walk).
        .executableTarget(name: "GuestCaptureProbe", dependencies: ["GuestCapture"],
                          cSettings: [.unsafeFlags(["-O2"])]),
        // Installs the iOS SDK from a local Range server, for scripts/sdk-e2e.sh.
        .executableTarget(name: "SDKFetchE2E", dependencies: ["EditRunKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "EditRunKit", dependencies: [.product(name: "AgentKit", package: "agentkit-swift")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "EditRunKitTests", dependencies: ["EditRunKit", .product(name: "AgentKit", package: "agentkit-swift"),
                                                      "GuestCapture", "GuestCaptureProbe"],
                    resources: [.copy("Fixtures")],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
