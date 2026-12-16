/// Tells the open preview panes that a full-screen launch is coming (Run, tests, a run link, the Open App intent): each
/// pane closes, so nothing of a preview builds or launches over the app. Announce before the build that precedes the
/// launch, and again before the launch itself.
///
/// Owners are held weakly, so a pane that goes away needs no unregistering.
@MainActor
public final class AppTakeover {
    private struct Entry {
        weak var owner: AnyObject?
        let notify: @MainActor () -> Void
    }

    private var entries: [Entry] = []

    public init() {}

    /// Calls `handler` with `owner` on each announcement, until `owner` is gone or unregistered.
    public func register<Owner: AnyObject>(_ owner: Owner, _ handler: @escaping @MainActor (Owner) -> Void) {
        entries.append(Entry(owner: owner, notify: { [weak owner] in if let owner { handler(owner) } }))
    }

    public func unregister(_ owner: AnyObject) {
        entries.removeAll { $0.owner === owner || $0.owner == nil }
    }

    public func announce() {
        entries.removeAll { $0.owner == nil }
        for entry in entries { entry.notify() }
    }
}
