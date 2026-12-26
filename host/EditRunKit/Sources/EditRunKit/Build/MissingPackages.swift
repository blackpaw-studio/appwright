import AgentKit
import Foundation

/// The pinned releases whose sources aren't on the device. A release that is there is used as it is, even one cached
/// from another commit: replacing it would take it from the project that pinned that commit, and need the network.
public struct MissingPackages: Sendable {
    public let pins: [PackagesResolved.Pin]

    /// Nil when there is nothing to fetch. A list with a pin that can't be read fetches nothing either: the build says
    /// what is wrong with it.
    public init?(projectDirectory: URL, store: PackageSourceStore) {
        guard let resolved = try? PackagesResolved.load(from: projectDirectory) else { return nil }
        var missing: [PackagesResolved.Pin] = []
        for pin in resolved.pins {
            guard let identity = try? PackageURL.normalize(pin.url), let version = SemanticVersion(tag: pin.tag) else { return nil }
            let tag = PackageTag(name: pin.tag, version: version, commit: pin.commit)
            if store.existingEntry(for: identity, tag: tag) == nil { missing.append(pin) }
        }
        guard !missing.isEmpty else { return nil }
        pins = missing
    }

    /// Downloads them, checked against their pins. Throws `PackagePinsError` or `CancellationError`.
    public func fetch(_ setup: PackageSetup) async throws {
        // `PackagePins` takes a project's list, and would also replace cached releases it named: give it only these.
        let list = FileManager.default.temporaryDirectory.appendingPathComponent("missing-packages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: list, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: list) }
        let requirements = pins.map { PackagesResolved.Requirement(url: $0.url, version: $0.tag) }
        try PackagesResolved(requirements: requirements, pins: pins).save(to: list)
        try await PackagePins(setup: setup).ensureAll(in: list)
    }
}
