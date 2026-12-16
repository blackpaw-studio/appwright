import Foundation
import Testing
@testable import EditRunKit

@MainActor
struct ChatComposerDraftTests {
    @Test func draftSurvivesWhenAnotherSheetIsBuiltOnTheSameSession() {
        let session = FakeSession()
        session.draft.text = "make the button blue"
        session.draft.attachments.add(name: "bad.zip", .failure(.unsupportedType("zip")))

        let reopened = FakeSheet(draft: session.draft)

        #expect(reopened.draft.text == "make the button blue")
        #expect(reopened.draft.attachments.chips.map(\.name) == ["bad.zip"])
    }

    @Test func clearingDropsTextAndChips() {
        let draft = ChatComposerDraft()
        draft.text = "hello"
        draft.attachments.add(name: "bad.zip", .failure(.unsupportedType("zip")))

        draft.clear()

        #expect(draft.isEmpty)
    }
}

/// Stand-ins: the session owns the draft, a sheet only reads it.
@MainActor private final class FakeSession { let draft = ChatComposerDraft() }
@MainActor private struct FakeSheet { let draft: ChatComposerDraft }
