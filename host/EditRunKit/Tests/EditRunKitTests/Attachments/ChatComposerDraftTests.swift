import Foundation
import Testing
@testable import EditRunKit

@MainActor
struct ChatDraftStoreTests {
    private let a = UUID()
    private let b = UUID()

    private func write(_ text: String, chip: String? = nil, into store: ChatDraftStore) {
        store.live.text = text
        if let chip { store.live.attachments.add(name: chip, .failure(.unsupportedType("zip"))) }
    }

    @Test func eachChatKeepsItsOwnDraft() {
        let store = ChatDraftStore()
        write("for A", chip: "a.zip", into: store)

        store.switchChat(from: a, to: b)
        #expect(store.live.isEmpty)

        write("for B", into: store)
        store.switchChat(from: b, to: a)
        #expect(store.live.text == "for A")
        #expect(store.live.attachments.chips.map(\.name) == ["a.zip"])

        store.switchChat(from: a, to: b)
        #expect(store.live.text == "for B")
    }

    @Test func clearingAfterASendEmptiesOnlyThatChat() {
        let store = ChatDraftStore()
        write("for A", into: store)
        store.switchChat(from: a, to: b)
        write("for B", into: store)
        store.switchChat(from: b, to: a)

        store.live.clear() // Send in A

        store.switchChat(from: a, to: b)
        #expect(store.live.text == "for B")
        store.switchChat(from: b, to: a)
        #expect(store.live.isEmpty)
    }

    @Test func leavingAChatWithNoIDDropsItsDraft() {
        let store = ChatDraftStore()
        write("typed in a chat with no request yet", into: store)

        store.switchChat(from: nil, to: a)

        #expect(store.live.isEmpty)
        store.switchChat(from: a, to: nil)
        #expect(store.live.isEmpty)
    }

    @Test func switchingToTheSameChatKeepsTheLiveDraft() {
        let store = ChatDraftStore()
        write("keep", into: store)
        store.switchChat(from: a, to: a)
        #expect(store.live.text == "keep")
    }

    @Test func forgettingAChatDropsItsDraft() {
        let store = ChatDraftStore()
        write("for A", into: store)
        store.switchChat(from: a, to: b)

        store.forget(a)

        store.switchChat(from: b, to: a)
        #expect(store.live.isEmpty)
    }

    @Test func aSwitchIsRefusedWhileFilesAreStagingAndAllowedAfter() {
        let store = ChatDraftStore()
        write("for A", into: store)
        store.live.attachments.beginStaging(1)
        #expect(!store.canSwitch)

        let switched = store.switchChat(from: a, to: b)

        #expect(!switched)
        #expect(store.live.text == "for A")
        #expect(store.live.attachments.isStaging)

        store.live.attachments.finishStaging(1)
        #expect(store.canSwitch)
        #expect(store.switchChat(from: a, to: b))
        #expect(store.live.isEmpty)
    }
}
