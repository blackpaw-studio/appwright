import Foundation
import Observation

/// The unsent message of one agent chat: its text and its attachment chips. It lives on the chat's session, not on
/// the sheet, so swiping the sheet shut or opening the preview doesn't lose it. Sending or clearing the chat resets it.
@MainActor @Observable
public final class ChatComposerDraft {
    public var text = ""
    public var attachments = AttachmentDraft()

    public init() {}

    public var isEmpty: Bool { text.isEmpty && attachments.isEmpty }

    /// Drops the text and every chip. (Deleting the staged files is the composer's job.)
    public func clear() {
        text = ""
        attachments = AttachmentDraft()
    }
}
