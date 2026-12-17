import Foundation

/// What was true when a build was installed, kept beside its pristine snapshot so Export can tell whether the
/// project has changed since. `inputsDigest` is nil when the digest couldn't be computed; that reads as "unknown".
public struct SnapshotStamp: Codable, Equatable, Sendable {
    public let inputsDigest: String?
    public let buildNumber: Int
    public let builtAt: Date

    public init(inputsDigest: String?, buildNumber: Int, builtAt: Date) {
        self.inputsDigest = inputsDigest; self.buildNumber = buildNumber; self.builtAt = builtAt
    }
}
