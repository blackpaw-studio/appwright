import AgentKitUI
import Foundation

extension AgentChatViewModel {
    /// Screenshot scenes (`-ui-demo agent-chat-*`) open the chat on one screen or scrolled to one place. Release builds
    /// see no launch arguments, so this does nothing there.
    func applyDebugLaunch(arguments: [String] = DebugLaunch.arguments) {
        func has(_ flags: Set<String>) -> Bool { !flags.isDisjoint(with: arguments) }
        if arguments.contains("agent-newchat-confirm") {
            route = .confirmNewChat
        } else if arguments.contains("agent-chat-model-picker") {
            route = .modelPicker
        } else if arguments.contains(where: { $0.hasPrefix("agent-chats") }) {
            route = .chats
        }
        var options = AgentChatDebugOptions()
        // Scenes whose point is the first request's log open it on launch.
        options.expandsFirstRequest = has(["agent-chat-assets", "agent-chat-web", "agent-chat-screenshot", "agent-chat-steps",
                                           "agent-chat-steps-failed", "agent-chat-run-hang", "agent-chat-tests"])
        options.scrollsToEndOnOpen = has(["agent-chat-retry", "agent-chat-answer", "agent-chat-built-reply",
                                          "agent-chat-review-findings", "agent-chat-review-clean"])
        options.startsScrolledToBottom = DebugLaunch.startsScrolledToBottom
        // `-ui-demo-scroll-y <points>`: the transcript opens scrolled that far down, for screenshot scripts.
        if let i = arguments.firstIndex(of: "-ui-demo-scroll-y"), arguments.contains("-ui-demo"), i + 1 < arguments.count {
            options.scrollOffset = Double(arguments[i + 1])
        }
        if arguments.contains("agent-chats-rename") {
            options.chatListPanel = .rename
        } else if arguments.contains("agent-chats-delete") {
            options.chatListPanel = .delete
        }
        debugOptions = options
    }
}
