import AgentKit
import Foundation

/// One line about a build or a launch, worded for both of its readers: the person's language on screen, English for the
/// model and the logs. The app target's catalog holds the keys its resources name.
public struct BuildMessage: Equatable, Sendable {
    public let user: String
    public let model: String

    public init(user: String, model: String) {
        self.user = user
        self.model = model
    }

    public init(_ text: LocalizedStringResource) {
        self.init(user: text.string(for: .user), model: text.string(for: .model))
    }

    public init(error: any Error) {
        self.init(user: error.message(for: .user), model: error.message(for: .model))
    }

    /// A sentence around an error's own words: each rendering carries the cause in its own language.
    public init(cause: any Error, _ sentence: (String) -> LocalizedStringResource) {
        self.init(user: sentence(cause.message(for: .user)).string(for: .user),
                  model: sentence(cause.message(for: .model)).string(for: .model))
    }
}

/// The launch notice for a blocked launch as the agent reads it: `StoreCopy`'s sentences for an unknown store, never
/// translated.
public enum LaunchBlockedModelText {
    public static func text(_ outcome: GuestLaunchRecord.Outcome, detail: String?) -> String {
        switch outcome {
        case .certificateMissing: "No signing certificate. \(StoreCopy.importCertificateHint(nil, audience: .model))"
        case .signatureRejected: StoreCopy.signatureRejectedHint(nil, audience: .model)
        case .extensionMissing: StoreCopy.runtimeMissingHint(for: .model)
        default: "Couldn't launch the app\(detail.map { ": \($0)" } ?? ".")"
        }
    }
}
