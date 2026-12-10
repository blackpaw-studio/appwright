import Foundation

/// What went into a guest bundle beside its code, for `result.json`.
public struct PackagedAssets: Codable, Equatable, Sendable {
    public let names: [String]
    public let totalBytes: Int
    public init(names: [String], totalBytes: Int) { self.names = names; self.totalBytes = totalBytes }
}

/// Lays out a guest `.app`: the executable, `Info.plist` and the project's assets at the bundle root, where
/// `Bundle.main.url(forResource:withExtension:)` finds them. Pure `FileManager` work, so it is testable here.
public enum GuestBundleAssembler {
    public enum Failure: Error, Equatable, LocalizedError {
        case assetClashesWithBundle(String)
        public var errorDescription: String? {
            switch self {
            case .assetClashesWithBundle(let name): "The asset \(name) would overwrite a file the app bundle needs."
            }
        }
    }

    /// Replaces any bundle already at `app`. Assets are cloned (`copyItem` clones on APFS), never moved.
    @discardableResult
    public static func assemble(executable: URL, executableName: String, infoPlist: Data, assets: [URL],
                                into app: URL) throws -> PackagedAssets {
        let fm = FileManager.default
        let reserved = [executableName, "Info.plist", "_CodeSignature"]
        for asset in assets where reserved.contains(asset.lastPathComponent) {
            throw Failure.assetClashesWithBundle(asset.lastPathComponent)
        }
        try? fm.removeItem(at: app)
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let exe = app.appendingPathComponent(executableName)
        try fm.copyItem(at: executable, to: exe)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        try infoPlist.write(to: app.appendingPathComponent("Info.plist"))
        var total = 0
        for asset in assets {
            try fm.copyItem(at: asset, to: app.appendingPathComponent(asset.lastPathComponent))
            total += (try fm.attributesOfItem(atPath: asset.path)[.size] as? Int) ?? 0
        }
        return PackagedAssets(names: assets.map(\.lastPathComponent).sorted(), totalBytes: total)
    }
}
