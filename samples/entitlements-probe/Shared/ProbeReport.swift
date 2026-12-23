import Foundation

/// What this install was really granted, read once per launch.
struct ProbeReport {
    struct Group: Identifiable {
        let id: String
        /// Where the ID came from.
        let source: String
        let isAvailable: Bool
    }

    static let declaredGroup = "group.studio.blackpaw.probe"

    let appName: String
    let bundleID: String
    let profileEntitlements: String
    let altAppGroups: [String]
    let groups: [Group]
    /// Launches counted in the first container that opens; nil when none does.
    let counter: Int?

    static func make(bundle: Bundle = .main) -> ProbeReport {
        let entitlements = ProvisioningProfile.entitlements(in: bundle)
        let alt = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        let team = entitlements?["com.apple.developer.team-identifier"] as? String

        var candidates = [(id: declaredGroup, source: "as declared")]
        if let team { candidates.append((id: "\(declaredGroup).\(team)", source: "declared ID + team ID")) }
        for id in alt where !candidates.contains(where: { $0.id == id }) { candidates.append((id: id, source: "ALTAppGroups")) }

        let groups = candidates.map { Group(id: $0.id, source: $0.source, isAvailable: container($0.id) != nil) }
        return ProbeReport(
            appName: bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Entitlements Probe",
            bundleID: bundle.bundleIdentifier ?? "none",
            profileEntitlements: entitlements.map(ProvisioningProfile.describe) ?? "no embedded.mobileprovision",
            altAppGroups: alt, groups: groups,
            counter: groups.first(where: \.isAvailable).flatMap { countLaunch(in: $0.id) })
    }

    private static func container(_ id: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }

    /// Adds one to the count in the group's container. Nil when the container can't be written, which counts as not granted.
    private static func countLaunch(in id: String) -> Int? {
        guard let file = container(id)?.appendingPathComponent("probe-launches.txt") else { return nil }
        let previous = (try? String(contentsOf: file, encoding: .utf8)).flatMap(Int.init) ?? 0
        do { try String(previous + 1).write(to: file, atomically: true, encoding: .utf8) } catch { return nil }
        return previous + 1
    }
}

/// The profile the signer put in the app: a signed container with an XML plist inside.
enum ProvisioningProfile {
    static func entitlements(in bundle: Bundle) -> [String: Any]? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil)
        else { return nil }
        return (plist as? [String: Any])?["Entitlements"] as? [String: Any]
    }

    static func describe(_ entitlements: [String: Any]) -> String {
        entitlements.sorted { $0.key < $1.key }
            .map { key, value in
                let text = (value as? [Any]).map { $0.map { "\($0)" }.joined(separator: ", ") } ?? "\(value)"
                return "\(key) = \(text)"
            }
            .joined(separator: "\n")
    }
}
