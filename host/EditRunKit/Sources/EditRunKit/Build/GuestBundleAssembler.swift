import Foundation

/// What went into a guest bundle beside its code, for `result.json`.
public struct PackagedAssets: Codable, Equatable, Sendable {
    public let names: [String]
    public let totalBytes: Int
    public init(names: [String], totalBytes: Int) { self.names = names; self.totalBytes = totalBytes }
}

/// Lays out a guest `.app`: the executable, `Info.plist` and the project's assets at their relative paths, where
/// `Bundle.main.url(forResource:withExtension:subdirectory:)` finds them. Pure `FileManager` work, so it is testable here.
public enum GuestBundleAssembler {
    public enum Failure: Error, Equatable, LocalizedError {
        case assetClashesWithBundle(String)
        case invalidAssetPath(String)
        public var errorDescription: String? {
            switch self {
            case .assetClashesWithBundle(let name): "The asset \(name) would overwrite a file the app bundle needs."
            case .invalidAssetPath(let path): "The asset path \"\(path)\" is not valid inside an app bundle."
            }
        }
    }

    /// Replaces any bundle already at `app`. Assets are cloned (`copyItem` clones on APFS), never moved, to the same
    /// relative path under `app`. The plist is serialized last, so keys that depend on the assets can be set by the caller
    /// before this call and nothing here has to know them.
    @discardableResult
    public static func assemble(executable: URL, executableName: String, infoPlist: [String: Any],
                                assets: [(path: String, url: URL)], into app: URL) throws -> PackagedAssets {
        let fm = FileManager.default
        // Defence in depth: the store and `AssetPath` already refuse these, but this is what writes into the `.app`.
        for asset in assets {
            let parts = asset.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard (1...AssetPath.maxDepth).contains(parts.count), parts.allSatisfy(AssetName.isPlainName) else {
                throw Failure.invalidAssetPath(asset.path)
            }
            if AssetPath.isReservedTopLevel(parts[0], executableName: executableName) { throw Failure.assetClashesWithBundle(asset.path) }
        }
        try? fm.removeItem(at: app)
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let exe = app.appendingPathComponent(executableName)
        try fm.copyItem(at: executable, to: exe)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        var total = 0
        for asset in assets {
            let target = app.appendingPathComponent(asset.path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: asset.url, to: target)
            total += (try fm.attributesOfItem(atPath: asset.url.path)[.size] as? Int) ?? 0
        }
        let plist = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plist.write(to: app.appendingPathComponent("Info.plist"))
        return PackagedAssets(names: assets.map(\.path).sorted(), totalBytes: total)
    }
}
