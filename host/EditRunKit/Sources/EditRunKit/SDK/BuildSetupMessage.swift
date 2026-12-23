import AgentKit
import Foundation

/// What a build says when its SDK or toolchain setup fails.
public enum BuildSetupMessage {
    /// The SDK advice only when the SDK is what's missing, otherwise the error's own words (the linker runtime failing
    /// to unpack must not send the user off to download an SDK they have).
    public static func message(for error: any Error, sdkMissing: LocalizedStringResource) -> BuildMessage {
        error is SDKLocatorError ? BuildMessage(sdkMissing) : BuildMessage(error: error)
    }

    /// The project is pinned to an SDK that isn't installed. The agent is told to ask; the person is told what to do.
    public static func projectSDKMissing(_ version: String) -> BuildMessage {
        BuildMessage(
            user: LocalizedStringResource("This project uses the iOS \(version) SDK, which isn't installed. Download it, or switch the project's SDK in Build Settings.",
                                          bundle: .module).string(for: .user),
            model: "This project uses the iOS \(version) SDK, which isn't installed. Ask the user to download it or switch the project's SDK in Build Settings.")
    }
}
