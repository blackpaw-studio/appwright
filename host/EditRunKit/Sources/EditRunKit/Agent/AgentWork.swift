import Foundation

/// What one project's agent is doing, as far as another project's preview cares.
public struct AgentWork: Equatable, Sendable {
    public let projectID: UUID
    /// A request is in flight, including one that waits (see `isWaiting`).
    public let isRunning: Bool
    /// The request has ended but its turn hasn't: the app it built is launching, or its leftover messages are being sent
    /// as the next request.
    public let isWrappingUp: Bool
    /// The request is parked on a question, the network or the app being opened, live or left from before a relaunch.
    public let isWaiting: Bool

    public init(projectID: UUID, isRunning: Bool, isWrappingUp: Bool, isWaiting: Bool) {
        self.projectID = projectID
        self.isRunning = isRunning
        self.isWrappingUp = isWrappingUp
        self.isWaiting = isWaiting
    }

    /// Whether `projectID`'s preview must wait. All projects share the compiler and the one guest, so an agent at work in
    /// any of them counts. A parked one uses neither and may never be answered: it only locks its own project's editor.
    public static func holdsPreview(of projectID: UUID, _ all: [AgentWork]) -> Bool {
        all.contains { work in
            if work.projectID == projectID, work.isWaiting { return true }
            return work.isWrappingUp || (work.isRunning && !work.isWaiting)
        }
    }
}
