import AgentKit
import EditRunKit
import Foundation
import Testing

/// An error on a translated device: the person reads one language, the model another.
private struct TranslatedError: AudienceDescribing {
    func description(for audience: TextAudience) -> String {
        audience == .user ? "缓存已损坏" : "The cache is damaged."
    }
}

@Suite struct BuildMessageTests {
    @Test("The model reads an error in English while the person reads it in their language")
    func errorTextSplitsByAudience() {
        let message = BuildMessage(error: TranslatedError())

        #expect(message.user == "缓存已损坏")
        #expect(message.model == "The cache is damaged.")
    }

    @Test("A sentence around an error gives the model no translated cause")
    func nestedCauseKeepsItsAudience() {
        let message = BuildMessage(cause: TranslatedError()) { "Snapshot failed: \($0)" }

        #expect(message.user == "Snapshot failed: 缓存已损坏")
        #expect(message.model == "Snapshot failed: The cache is damaged.")
    }
}

/// What the agent is told when signing blocks a launch: the notice's English sentences, whatever the UI language.
@Suite struct LaunchBlockedModelTextTests {
    @Test("Reads like the notice does in English", arguments: [
        (GuestLaunchRecord.Outcome.certificateMissing, "No signing certificate. \(StoreCopy.importCertificateHint(nil))"),
        (.signatureRejected, StoreCopy.signatureRejectedHint(nil)),
        (.extensionMissing, StoreCopy.runtimeMissingHint),
        (.launchFailed, "Couldn't launch the app: boom"),
    ])
    func matchesTheNotice(outcome: GuestLaunchRecord.Outcome, expected: String) {
        #expect(LaunchBlockedModelText.text(outcome, detail: "boom") == expected)
    }
}
