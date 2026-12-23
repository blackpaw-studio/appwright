import Foundation
import AgentKit

/// Which packages a best-effort import asks for: a parsed `Package.swift`'s direct dependencies (at their pinned
/// versions when SwiftPM pinned them), else every GitHub pin in a SwiftPM `Package.resolved`.
enum ImportPackagePlanner {
    struct Outcome {
        var requests: [PackageRequest] = []
        var warnings: [ImportReport.Warning] = []

        /// The first request for each package.
        func withEachPackageOnce() -> Outcome {
            var seen = Set<String>()
            return Outcome(requests: requests.filter { seen.insert($0.url).inserted }, warnings: warnings)
        }
    }

    /// One pin from a SwiftPM `Package.resolved` (format 1, 2 or 3).
    struct Pin: Equatable {
        let location: String
        let version: String?
    }

    /// `normalize` is asked once for each dependency and pin.
    static func plan(_ tree: ImportTree, normalize: (String) throws -> PackageIdentity = PackageURL.normalize) -> Outcome {
        let pins = (resolvedPath(tree).flatMap { try? tree.read($0) }.map(Self.pins(from:)) ?? [])
            .map { (pin: $0, identity: try? normalize($0.location)) }
        var outcome = Outcome()
        if let path = manifestPath(tree) {
            do {
                let source = String(decoding: try tree.read(path), as: UTF8.self)
                guard UntrustedText.isUsableSource(source) else { throw UnusableSource() }
                let versions = Dictionary(pins.compactMap { pin, identity in identity.map { ($0, pin.version) } }, uniquingKeysWith: { a, _ in a })
                for dependency in try PackageManifest.parse(source).dependencies {
                    let identity = try? normalize(dependency.url)
                    add(dependency, identity: identity, pinned: identity.flatMap { versions[$0] ?? nil }, to: &outcome)
                }
                return outcome.withEachPackageOnce()
            } catch {
                outcome.warnings.append(.packageManifestUnreadable(describe(error)))
            }
        }
        for (pin, identity) in pins { add(pin, identity: identity, to: &outcome) }
        return outcome.withEachPackageOnce()
    }

    /// A `Package.swift` that would take the manifest's reader far longer than its size says.
    private struct UnusableSource: LocalizedError {
        var errorDescription: String? { ImportReport.SkipReason.invalidContents.text }
    }

    private static func add(_ dependency: PackageManifest.Dependency, identity: PackageIdentity?, pinned: String?, to outcome: inout Outcome) {
        guard let identity else {
            outcome.warnings.append(.packageNotOnGitHub(dependency.url))
            return
        }
        let version = pinned.flatMap(SemanticVersion.init(tag:)).map { VersionRequirement.exact($0).syntax }
        switch (version, dependency.requirement) {
        case (let version?, _): outcome.requests.append(PackageRequest(url: identity.canonicalURL, version: version))
        case (nil, .versions(let requirement)): outcome.requests.append(PackageRequest(url: identity.canonicalURL, version: requirement.syntax))
        case (nil, .unsupported): outcome.warnings.append(.packageWithoutVersion(dependency.url))
        }
    }

    private static func add(_ pin: Pin, identity: PackageIdentity?, to outcome: inout Outcome) {
        guard let identity else {
            outcome.warnings.append(.packageNotOnGitHub(pin.location))
            return
        }
        guard let version = pin.version.flatMap(SemanticVersion.init(tag:)) else {
            outcome.warnings.append(.packageWithoutVersion(pin.location))
            return
        }
        outcome.requests.append(PackageRequest(url: identity.canonicalURL, version: VersionRequirement.exact(version).syntax))
    }

    // MARK: Finding the files

    /// The folder SwiftPM files are looked for in: the root, else the single top folder.
    private static func bases(_ tree: ImportTree) -> [String] {
        [""] + (ImportMapper.singleTopFolder(tree).map { ["\($0)/"] } ?? [])
    }

    private static func manifestPath(_ tree: ImportTree) -> String? {
        for base in bases(tree) {
            let names = tree.files.map(\.path).filter { $0.hasPrefix(base) }.map { String($0.dropFirst(base.count)) }
                .filter { !$0.contains("/") }
            if let name = ManifestSelector.select(from: names) { return base + name }
        }
        return nil
    }

    /// `Package.resolved` beside the manifest, else the first one Xcode keeps in a project or workspace.
    private static func resolvedPath(_ tree: ImportTree) -> String? {
        for base in bases(tree) where tree.contains(base + "Package.resolved") { return base + "Package.resolved" }
        let xcode = [".xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved",
                     ".xcworkspace/xcshareddata/swiftpm/Package.resolved"]
        return tree.files.map(\.path).first { path in
            xcode.contains { suffix in
                guard path.hasSuffix(suffix) else { return false }
                let folder = path.dropLast(suffix.count)
                return !folder.isEmpty && !folder.hasSuffix("/")
            }
        }
    }

    // MARK: Parsing

    /// Decoded rather than read as Foundation objects, whose hashes an attacker can make collide. Fields of the wrong type are
    /// ignored; a list with anything but objects in it isn't one of pins.
    static func pins(from data: Data) -> [Pin] {
        struct File: Decodable {
            struct Object: Decodable { @Lenient var pins: [Entry]? }
            @Lenient var pins: [Entry]?
            @Lenient var object: Object?
        }
        struct Entry: Decodable {
            struct State: Decodable { @Lenient var version: String? }
            @Lenient var location: String?
            @Lenient var repositoryURL: String?
            @Lenient var state: State?
        }
        guard UntrustedText.isUsableJSON(data), let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return (file.pins ?? file.object?.pins ?? []).compactMap { entry in
            (entry.location ?? entry.repositoryURL).map { Pin(location: $0, version: entry.state?.version) }
        }
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? PackageManifestError { return error.message }
        return (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}

/// A field that is nil when it is missing or has another type.
@propertyWrapper
private struct Lenient<Value: Decodable>: Decodable {
    var wrappedValue: Value?

    init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }
    init(from decoder: any Decoder) throws { wrappedValue = try? Value(from: decoder) }
}

private extension KeyedDecodingContainer {
    func decode<Value>(_ type: Lenient<Value>.Type, forKey key: Key) throws -> Lenient<Value> {
        Lenient(wrappedValue: try? decodeIfPresent(Value.self, forKey: key))
    }
}
