import Foundation

/// What was true when a build was installed, kept beside its pristine snapshot so Export can tell whether the
/// project has changed since. `inputsDigest` is nil when the digest couldn't be computed; that reads as "unknown".
public struct SnapshotStamp: Codable, Equatable, Sendable {
    public let inputsDigest: String?
    public let buildNumber: Int
    public let builtAt: Date
    /// The project's `Info.plist` as this build read it, so an export ships what was built even when the file has changed
    /// since. Nil when there was none, and in stamps from before projects could have one.
    public let projectInfoPlist: Data?

    public init(inputsDigest: String?, buildNumber: Int, builtAt: Date, projectInfoPlist: Data? = nil) {
        self.inputsDigest = inputsDigest; self.buildNumber = buildNumber; self.builtAt = builtAt
        self.projectInfoPlist = projectInfoPlist
    }
}
