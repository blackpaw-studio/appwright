import AgentKit
import Foundation

/// The message for a failed build-environment setup: the SDK advice only when the SDK is what's missing, otherwise the
/// error's own words (the linker runtime failing to unpack must not send the user off to download an SDK they have).
public enum BuildSetupMessage {
    public static func text(for error: Error, sdkMissing: String, audience: TextAudience = .user) -> String {
        error is SDKLocatorError ? sdkMissing : error.message(for: audience)
    }
}
