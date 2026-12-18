import Foundation

/// How one `run` step went. The first four come from the guest (`GuestAct.m`); the rest are the host's.
public enum AgentStepStatus: String, Codable, Equatable, Sendable, CaseIterable {
    case ok, stale, notFound, noEffect
    /// No answer within the step's time; it ends the sequence.
    case timeout
    /// Not attempted: an earlier step timed out, or the app exited or was stopped.
    case notRun
    /// The guest answered with something unreadable or a status it doesn't have.
    case noAnswer

    public static let guestStatuses: Set<AgentStepStatus> = [.ok, .stale, .notFound, .noEffect]
}

/// A `shot` step's picture: the PNG the guest drew and what the screenshot pipeline made of it.
public struct StepShot: Equatable, Sendable {
    public let png: Data
    public let processed: ProcessedShot
    public init(png: Data, processed: ProcessedShot) { self.png = png; self.processed = processed }
}

public struct AgentStepResult: Equatable, Sendable {
    public let step: AgentRunStep
    public let status: AgentStepStatus
    /// The guest's tree after the step (`tree.txt` format), unparsed.
    public let tree: String?
    public let shot: StepShot?
    public init(step: AgentRunStep, status: AgentStepStatus, tree: String? = nil, shot: StepShot? = nil) {
        self.step = step; self.status = status; self.tree = tree; self.shot = shot
    }
}
