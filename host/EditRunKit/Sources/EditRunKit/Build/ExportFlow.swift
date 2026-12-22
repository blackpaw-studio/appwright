import Foundation

/// Whether the build an export would package still matches the project.
public enum ExportFreshness: Equatable, Sendable {
    /// Not inspected yet.
    case checking
    case upToDate
    /// The project's build inputs differ from the ones recorded at install.
    case changed
    /// Nothing recorded to compare with (a snapshot from before stamps existed, or a digest that couldn't be taken).
    case unknown

    /// Either side missing is unknown: this never guesses "up to date".
    public static func compare(recorded: String?, current: String?) -> ExportFreshness {
        guard let recorded, let current else { return .unknown }
        return recorded == current ? .upToDate : .changed
    }
}

/// The Export IPA sheet's state: which build it would package, whether that build is stale, and what is happening.
/// Pure, so every row of the sheet's behaviour is a unit test; the sheet's model performs the effects.
public struct ExportFlow: Equatable, Sendable {
    public struct BuildInfo: Equatable, Sendable {
        public let number: Int?
        /// Nil when the snapshot recorded no date.
        public let date: Date?
        public init(number: Int?, date: Date?) { self.number = number; self.date = date }
    }

    public enum Action: Equatable, Sendable { case export, rebuildAndExport }

    public struct Control: Equatable, Sendable {
        public let action: Action
        public let isEnabled: Bool
        public init(action: Action, isEnabled: Bool) { self.action = action; self.isEnabled = isEnabled }
    }

    public enum Activity: Equatable, Sendable {
        case idle
        case rebuilding(String)
        case rebuildFailed(String)
        case exporting
        case exportFailed(String)
        case ready(URL)
    }

    public enum Event: Equatable, Sendable {
        /// The snapshot was read and compared; `build` is nil when there is no snapshot.
        case inspected(build: BuildInfo?, freshness: ExportFreshness)
        /// The user chose a button.
        case perform(Action)
        case rebuildPhase(String)
        case rebuildFailed(String)
        /// The rebuild installed; the new snapshot was inspected.
        case rebuilt(build: BuildInfo?, freshness: ExportFreshness)
        case exportSucceeded(URL)
        case exportFailed(String)
        /// The sheet went off screen. When something else covers it (a guest's full-screen cover) it is still open and
        /// comes back, so nothing is cancelled. Otherwise it was dismissed: a running compile finishes, but nothing more happens.
        case dismissed(isCovered: Bool)
    }

    public static let initialPhaseText = String(localized: "Building…", bundle: .module)

    public private(set) var build: BuildInfo?
    public private(set) var freshness = ExportFreshness.checking
    public private(set) var activity = Activity.idle
    public private(set) var isCancelled = false

    public init() {}

    public var hasSnapshot: Bool { build != nil }
    /// True only when the digests matched. Checking and unknown never say so.
    public var claimsUpToDate: Bool { freshness == .upToDate }
    public var hasChangesSinceBuild: Bool { freshness == .changed }

    public var isBusy: Bool {
        switch activity {
        case .rebuilding, .exporting: true
        default: false
        }
    }

    /// The prominent button, nil while busy or once the file is ready.
    public var primary: Control? { controls.primary }
    public var secondary: Control? { controls.secondary }

    private var controls: (primary: Control?, secondary: Control?) {
        func on(_ action: Action) -> Control { Control(action: action, isEnabled: true) }
        switch activity {
        case .rebuilding, .exporting, .ready: return (nil, nil)
        case .rebuildFailed: return hasSnapshot ? (on(.rebuildAndExport), on(.export)) : (on(.rebuildAndExport), nil)
        case .idle, .exportFailed: break
        }
        guard hasSnapshot else {
            return freshness == .checking ? (Control(action: .export, isEnabled: false), nil) : (on(.rebuildAndExport), nil)
        }
        switch freshness {
        case .checking: return (Control(action: .export, isEnabled: false), nil)
        case .upToDate: return (on(.export), nil)
        case .changed: return (on(.rebuildAndExport), on(.export))
        case .unknown: return (on(.export), on(.rebuildAndExport))
        }
    }

    /// Applies `event`; false when it didn't apply (out of order, a double tap, after cancel) and nothing changed.
    @discardableResult
    public mutating func reduce(_ event: Event) -> Bool {
        if case .dismissed(let isCovered) = event {
            guard !isCovered else { return false }
            isCancelled = true
            return true
        }
        guard !isCancelled else { return false }
        switch (event, activity) {
        case let (.inspected(build, freshness), .idle) where self.freshness == .checking:
            self.build = build; self.freshness = freshness
        case let (.perform(action), .idle), let (.perform(action), .rebuildFailed), let (.perform(action), .exportFailed):
            guard [primary, secondary].contains(where: { $0 == Control(action: action, isEnabled: true) }) else { return false }
            activity = action == .export ? .exporting : .rebuilding(Self.initialPhaseText)
        case let (.rebuildPhase(text), .rebuilding):
            activity = .rebuilding(text)
        case let (.rebuildFailed(message), .rebuilding):
            activity = .rebuildFailed(message)
        case let (.rebuilt(build, freshness), .rebuilding):
            self.build = build; self.freshness = freshness; activity = .exporting
        case let (.exportSucceeded(url), .exporting):
            activity = .ready(url)
        case let (.exportFailed(message), .exporting):
            activity = .exportFailed(message)
        default:
            return false
        }
        return true
    }
}
