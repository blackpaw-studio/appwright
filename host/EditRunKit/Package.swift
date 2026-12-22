// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EditRunKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "EditRunKit", targets: ["EditRunKit"])],
    dependencies: [
        // The agent, its tools and the project model. Absolute so it resolves from any worktree.
        .package(url: "https://github.com/blackpaw-studio/agentkit-swift.git", exact: "0.3.0"),
    ],
    targets: [
        // Guest-side crash capture, plain C so LiveProcess and the macOS probe tests share it.
        .target(name: "GuestCapture"),
        // -O2 so the probe's frameless leaf is what a release guest looks like (no frame record to walk).
        .executableTarget(name: "GuestCaptureProbe", dependencies: ["GuestCapture"],
                          cSettings: [.unsafeFlags(["-O2"])]),
        // Installs the iOS SDK from a local Range server, for scripts/sdk-e2e.sh.
        .executableTarget(name: "SDKFetchE2E", dependencies: ["EditRunKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "EditRunKit", dependencies: [.product(name: "AgentKit", package: "agentkit-swift")],
                resources: [.process("Resources")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "EditRunKitTests", dependencies: ["EditRunKit", .product(name: "AgentKit", package: "agentkit-swift"),
                                                      "GuestCapture", "GuestCaptureProbe"],
                    resources: [.copy("Fixtures")],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
