import Foundation

/// Launch arguments for screenshot scenes, demos and e2e scripts. Release builds see none: every read of the
/// process's arguments for those goes through here, so it compiles away outside DEBUG.
enum DebugLaunch {
    static var arguments: [String] {
        #if DEBUG
        ProcessInfo.processInfo.arguments
        #else
        []
        #endif
    }

    static func contains(_ flag: String) -> Bool { arguments.contains(flag) }

    static func containsAny(of flags: Set<String>) -> Bool { !flags.isDisjoint(with: arguments) }

    /// `-ui-demo <scene> -ui-demo-scroll-bottom`: screenshot scenes that show the end of a long form.
    @MainActor static var startsScrolledToBottom: Bool {
        #if DEBUG
        UIDemo.startsScrolledToBottom(arguments)
        #else
        false
        #endif
    }
}
