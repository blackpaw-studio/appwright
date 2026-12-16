import Foundation
import Observation

/// The unsent messages of one project's chats, one per chat. The composer edits `live`, the draft of the chat on
/// screen; switching chats parks it under that chat's ID and loads the target's (or an empty one), so a draft never
/// follows you into another chat and comes back when you return.
///
/// A chat with no ID yet (a new chat before its first request) has nowhere to park a draft: leaving it drops the
/// draft, as the empty chat itself goes away.
@MainActor @Observable
public final class ChatDraftStore {
    private struct Parked {
        let text: String
        let attachments: AttachmentDraft
    }

    public let live: ChatComposerDraft
    @ObservationIgnored private var parked: [UUID: Parked] = [:]

    public init(live: ChatComposerDraft? = nil) { self.live = live ?? ChatComposerDraft() }

    /// Parks the live draft under `from`, then makes `to`'s draft the live one. Staged files are left alone: the
    /// parked chips still point at them.
    public func switchChat(from: UUID?, to: UUID?) {
        guard from != to else { return }
        if let from, !live.isEmpty { parked[from] = Parked(text: live.text, attachments: live.attachments) }
        let next = to.flatMap { parked.removeValue(forKey: $0) }
        live.text = next?.text ?? ""
        live.attachments = next?.attachments ?? AttachmentDraft()
    }

    /// Drops a chat's parked draft (the chat was deleted). Returns its staged copies so the caller can delete them.
    @discardableResult
    public func forget(_ chat: UUID) -> [URL] {
        parked.removeValue(forKey: chat)?.attachments.stagedURLs ?? []
    }
}
