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
        /// A string catalog that doesn't compile; the error names the file.
        case catalog(CatalogError)
        /// A catalog's compiled output would overwrite a hand-written file at the same path.
        case compiledOutputClash(catalog: String, output: String, existing: String)
        public var errorDescription: String? {
            switch self {
            case .catalog(let error): error.errorDescription
            case .compiledOutputClash(let catalog, let output, let existing):
                "\(catalog) compiles to \(output), which clashes with \(existing). Delete one of them."
            case .assetClashesWithBundle(let name): "The asset \(name) would overwrite a file the app bundle needs."
            case .invalidAssetPath(let path): "The asset path \"\(path)\" is not valid inside an app bundle."
            }
        }
    }

    /// Replaces any bundle already at `app`. Assets are cloned (`copyItem` clones on APFS), never moved, to the same
    /// relative path under `app`; string catalogs are compiled to `.lproj` tables instead (see `GuestBundleLocalization`).
    /// The plist is serialized last, once the languages in the bundle are known: it gains `CFBundleDevelopmentRegion`
    /// (unless the caller set one) and, when any `.lproj` exists, `CFBundleLocalizations`.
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
        let localization = try GuestBundleLocalization.compile(assets: assets)
        try? fm.removeItem(at: app)
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let exe = app.appendingPathComponent(executableName)
        try fm.copyItem(at: executable, to: exe)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        var total = 0
        for asset in assets {
            total += (try fm.attributesOfItem(atPath: asset.url.path)[.size] as? Int) ?? 0
        }
        for asset in localization.copied {
            let target = app.appendingPathComponent(asset.path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: asset.url, to: target)
        }
        for output in localization.outputs {
            let target = app.appendingPathComponent(output.path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try output.data.write(to: target)
        }
        var info = infoPlist
        if info["CFBundleDevelopmentRegion"] == nil { info["CFBundleDevelopmentRegion"] = localization.developmentRegion }
        let languages = GuestBundleLocalization.languages(in: app)
        if !languages.isEmpty { info["CFBundleLocalizations"] = languages }
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: app.appendingPathComponent("Info.plist"))
        return PackagedAssets(names: assets.map(\.path).sorted(), totalBytes: total)
    }
}
