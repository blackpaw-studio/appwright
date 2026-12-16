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

    /// False while picked files are still being copied in: they would land in the other chat's draft, and the parked
    /// draft would wait for them forever.
    public var canSwitch: Bool { !live.attachments.isStaging }

    /// Parks the live draft under `from`, then makes `to`'s draft the live one. Refused (false) while files are
    /// staging. Staged files are left alone: the parked chips still point at them.
    @discardableResult
    public func switchChat(from: UUID?, to: UUID?) -> Bool {
        guard canSwitch else { return false }
        guard from != to else { return true }
        if let from, !live.isEmpty { parked[from] = Parked(text: live.text, attachments: live.attachments) }
        let next = to.flatMap { parked.removeValue(forKey: $0) }
        live.text = next?.text ?? ""
        live.attachments = next?.attachments ?? AttachmentDraft()
        return true
    }

    /// Drops a chat's parked draft (the chat was deleted). Returns its staged copies so the caller can delete them.
    @discardableResult
    public func forget(_ chat: UUID) -> [URL] {
        parked.removeValue(forKey: chat)?.attachments.stagedURLs ?? []
    }
}
