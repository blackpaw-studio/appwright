import CryptoKit
import Foundation
import AgentKit

/// Everything a build reads that the user controls. Toolchain, SDK build and host version are deliberately absent:
/// a host update must not mark every exported app stale, and the old build is still a valid app.
public struct BuildInputs: Sendable {
    /// A named file whose bytes are read only when the digest is computed.
    public struct File: Sendable {
        public let name: String
        public let load: @Sendable () throws -> Data
        public init(name: String, load: @escaping @Sendable () throws -> Data) { self.name = name; self.load = load }
    }

    public let bundleID: String
    public let settings: BuildSettings
    /// In `fileOrder`: the order is part of the build.
    public let sources: [File]
    /// Every file under `Assets/` by relative path, including `.xcstrings`.
    public let assets: [File]
    public let pins: [PackagesResolved.Pin]
    /// The project's `Info.plist`, byte for byte; nil when it has none.
    public let infoPlist: Data?

    public init(bundleID: String, settings: BuildSettings, sources: [File], assets: [File], pins: [PackagesResolved.Pin],
                infoPlist: Data? = nil) {
        self.bundleID = bundleID; self.settings = settings; self.sources = sources; self.assets = assets; self.pins = pins
        self.infoPlist = infoPlist
    }
}

/// A SHA-256 over `BuildInputs`, recorded when a build is installed and recomputed later to tell whether the project
/// has changed since. Unlike `SourceDigest` it reads assets and fails loudly on an unreadable file, because a guess
/// here would tell the user a stale build is current.
public enum InputsDigest {
    public static func compute(_ inputs: BuildInputs) throws -> String {
        var hasher = SHA256()
        func feed(_ data: Data) {
            withUnsafeBytes(of: UInt64(data.count).bigEndian) { hasher.update(bufferPointer: $0) }
            hasher.update(data: data)
        }
        func feed(_ text: String) { feed(Data(text.utf8)) }
        func section(_ tag: String, count: Int) { feed(tag); feed(String(count)) }

        feed("inputs-digest-v1")
        feed(inputs.bundleID)

        let settings = settingFields(inputs.settings)
        section("settings", count: settings.count)
        for (key, value) in settings { feed(key); feed(value) }

        section("sources", count: inputs.sources.count)
        for file in inputs.sources { feed(file.name); feed(try file.load()) }

        let assets = inputs.assets.sorted { $0.name < $1.name }
        section("assets", count: assets.count)
        for file in assets { feed(file.name); feed(try file.load()) }

        let pins = inputs.pins.sorted { ($0.url, $0.tag, $0.commit ?? "") < ($1.url, $1.tag, $1.commit ?? "") }
        section("pins", count: pins.count)
        for pin in pins { feed(pin.url); feed(pin.tag); feed(pin.commit ?? "") }

        // Only when there is one: digests recorded before this was an input must stay valid.
        if let infoPlist = inputs.infoPlist { section("info-plist", count: 1); feed(infoPlist) }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Named fields rather than the encoded manifest, so adding a setting later doesn't change old digests: a new
    /// setting joins this list only while it is non-default.
    private static func settingFields(_ settings: BuildSettings) -> [(String, String)] {
        [("swiftMode", String(settings.swiftMode.rawValue)),
         ("strictConcurrency", settings.effectiveConcurrency.rawValue),
         ("optimization", settings.optimization.rawValue),
         ("customFlags", settings.customFlags.joined(separator: "\n")),
         ("sdkVersion", settings.sdkVersion)]
    }
}
