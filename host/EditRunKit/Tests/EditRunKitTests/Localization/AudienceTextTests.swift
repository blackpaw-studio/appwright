import Foundation
import Testing
@testable import AgentKit
@testable import EditRunKit

/// Errors that reach a build message are read by two parties: the person in their language, the model in English.
/// `userTransform` stands in for a translated device.
@Suite struct AudienceTextTests {
    private func translated(_ body: () -> Void) {
        TextAudience.$userTransform.withValue({ "⟦\($0)⟧" }, operation: body)
    }

    private func expectSplit(_ error: any Error, english: String, _ location: SourceLocation = #_sourceLocation) {
        translated {
            #expect(error.localizedDescription == "⟦\(english)⟧", sourceLocation: location)
            #expect(error.message(for: .model) == english, sourceLocation: location)
        }
    }

    @Test func buildArgsErrors() {
        expectSplit(BuildArgsError.noSources, english: "The project has no .swift files to build.")
        expectSplit(BuildArgsError.testingUnavailable, english: "Tests are unavailable: Swift Testing isn't installed.")
    }

    @Test func linkerRuntimeErrors() {
        expectSplit(ClangRuntimeStore.Failure.missing("rt.a"), english: "this build of Appwright is missing its linker runtime (rt.a)")
    }

    @Test func catalogErrors() {
        expectSplit(CatalogError.malformed(file: "A.xcstrings", reason: "Unexpected end of file"),
                    english: "A.xcstrings isn't a valid string catalog: Unexpected end of file")
        expectSplit(CatalogError.unsupported(key: "hint", file: "A.xcstrings"),
                    english: "A.xcstrings: \"hint\" uses a device variation, which isn't supported. Use a plain string or a plural variation instead.")
    }

    @Test func rootFileErrors() {
        expectSplit(ProjectRootFileError.link(.infoPlist), english: "Info.plist is a link, not a file")
    }

    @Test func bundleAssemblyErrors() {
        expectSplit(GuestBundleAssembler.Failure.duplicateResourceBundle("P_T.bundle"),
                    english: "Two packages would both produce P_T.bundle.")
        translated {
            let nested = GuestBundleAssembler.Failure.catalog(.malformed(file: "A.xcstrings", reason: "bad"))
            #expect(nested.message(for: .model) == "A.xcstrings isn't a valid string catalog: bad")
            let package = GuestBundleAssembler.Failure.packageResources(bundle: "P_T.bundle", cause: nested)
            #expect(package.message(for: .model)
                    == "P_T.bundle has resources that can't be packaged: A.xcstrings isn't a valid string catalog: bad")
        }
    }

    @Test func buildSetupMessageFollowsTheAudience() {
        translated {
            let text = BuildSetupMessage.message(for: BuildArgsError.noSources, sdkMissing: "no SDK").model
            #expect(text == "The project has no .swift files to build.")
        }
    }

    /// The agent's app check reports why a launch was refused, so these reach the model too.
    @Test func launchRefusalHints() {
        translated {
            #expect(StoreCopy.importCertificateHint(nil, audience: .model) == "Import one from SideStore or AltStore in Settings.")
            #expect(StoreCopy.signatureRejectedHint(.altStore, audience: .model)
                    == "The signing certificate was rejected. Import it again from AltStore.")
            #expect(StoreCopy.runtimeMissingHint(for: .model).hasPrefix("Appwright's runtime extension is missing."))
            #expect(!StoreCopy.runtimeMissingHint(for: .model).contains("⟦"))
            #expect(StoreCopy.signatureRejectedHint(.altStore, audience: .user).hasPrefix("⟦"))
        }
    }
}

/// A launch record keeps English for the agent; the person reads the app's own sentences in their language.
@Suite struct LaunchDetailDisplayTests {
    @Test(arguments: [GuestSession.testsDidNotStart, GuestSession.beingDeleted, GuestSession.notInstalled,
                      GuestSession.previousDidNotExit])
    func ownSentencesAreTranslatedForTheScreen(detail: String) {
        TextAudience.$userTransform.withValue({ "⟦\($0)⟧" }) {
            #expect(GuestSession.displayDetail(detail) == "⟦\(detail)⟧")
        }
    }

    @Test func otherDetailsAreUnchanged() {
        #expect(GuestSession.displayDetail("sign failed: -67050") == "sign failed: -67050")
    }
}
