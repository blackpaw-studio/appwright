import AgentKit
import Foundation

/// A project's `Info.plist`, checked and ready to merge.
public struct ProjectInfoPlist {
    /// The project's keys without the protected ones.
    public let values: [String: Any]
    /// Every key the file has, protected ones included: what an edit of the file has to keep.
    let allValues: [String: Any]
    /// One per protected key the file sets, in file order.
    public let warnings: [InfoPlistWarning]
}

/// What a protected key's value has to be.
public enum InfoPlistValueType: Equatable, Sendable {
    case string, number, strings, dictionary

    fileprivate func matches(_ value: Any) -> Bool {
        switch self {
        case .string: value is String
        case .number: value is NSNumber
        case .strings: value is [String]
        case .dictionary: value is [String: Any]
        }
    }
}

/// How a project's `Info.plist` changes the one Appwright generates: every key is the project's to set, except those that
/// say which app this is, how it was built and which icon it has. Run and Export share this.
public enum InfoPlistMerge {
    static let protectedKeys: [String: InfoPlistValueType] = [
        "CFBundleIdentifier": .string,
        "CFBundleExecutable": .string,
        "CFBundlePackageType": .string,
        "CFBundleSupportedPlatforms": .strings,
        "MinimumOSVersion": .string,        // Build Settings
        "CFBundleVersion": .string,         // the build number
        "CFBundleIcons": .dictionary,       // AppIcon.png
        "CFBundleIcons~ipad": .dictionary,
        "CFBundleIconFiles": .strings,
        // LiveContainer's own keys, which it acts on when it opens a guest (`LCAppInfo.initWithBundlePath`). With the first
        // it replaces the bundle ID and the executable's name and rewrites the plist; the last starts a migration that
        // takes its settings for the app (data container, tweaks) from this plist.
        "LCBundleIdentifier": .string,
        "LCBundleExecutable": .string,
        "LCPatchRevision": .number,
    ]

    /// Real Info.plists nest a few levels. Each level is one more tab before every value when the plist is written.
    static let maxDepth = 32
    /// Room for the generated keys and the host's usage strings in what every reader of the bundle accepts.
    static let maxWrittenBytes = GuestInstaller.maxPlistBytes / 2

    /// Generated ⊕ project. Protected keys never get this far, so nothing here can fail.
    public static func merge(generated: [String: Any], project: ProjectInfoPlist?) -> [String: Any] {
        generated.merging(project?.values ?? [:]) { $1 }
    }

    public static func parse(_ data: Data) throws(InfoPlistError) -> ProjectInfoPlist {
        let text = String(decoding: data, as: UTF8.self)
        let start = text.unicodeScalars.first { !$0.properties.isWhitespace && $0 != "\u{FEFF}" }
        guard start == nil || start == "<" else { throw .notXML }

        let root: Any, format: PropertyListSerialization.PropertyListFormat
        do { (root, format) = try UntrustedPlist.read(data) } catch is UntrustedPlist.UnusableKey { throw .unusableKey } catch { throw .malformed(by: error) }
        guard format == .xml else { throw .notXML }
        guard let dictionary = root as? [String: Any] else { throw .notADictionary }
        guard isShallow(dictionary, levels: maxDepth) else { throw .tooLarge }

        let lines = InfoPlistKeyLines.scan(data).lines
        let protected = dictionary.keys
            .compactMap { key in protectedName(of: key).map { (key: key, name: $0, line: lines[key]) } }
            .sorted { ($0.line ?? 0, $0.name) < ($1.line ?? 0, $1.name) }  // the name: comparing hostile keys is slow
        for (key, name, line) in protected {
            guard let expected = protectedKeys[name], let value = dictionary[key], !expected.matches(value) else { continue }
            throw .wrongType(key: name, expected: expected, line: line)
        }

        let refused = Set(protected.map(\.key))
        let values = dictionary.filter { !refused.contains($0.key) }
        guard let written = try? PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0),
              written.count <= maxWrittenBytes else { throw .tooLarge }
        let warnings = protected.reduce(into: [InfoPlistWarning]()) { found, item in
            guard !found.contains(where: { $0.key == item.name }) else { return }
            found.append(InfoPlistWarning(key: item.name, line: item.line))
        }
        return ProjectInfoPlist(values: values, allValues: dictionary, warnings: warnings)
    }

    /// Whether Appwright keeps its own value for `key`, or leaves it out, whatever a project says.
    static func isProtected(_ key: String) -> Bool { protectedName(of: key) != nil }

    /// The protected key that `key` sets, if any. iOS reads `Key~iphone` and `Key-iphoneos` in place of `Key`.
    private static func protectedName(of key: String) -> String? {
        if protectedKeys[key] != nil { return key }
        let base = String(key.prefix { $0 != "~" && $0 != "-" })
        return protectedKeys[base] == nil ? nil : base
    }

    private static func isShallow(_ value: Any, levels: Int) -> Bool {
        guard levels > 0 else { return false }
        return switch value {
        case let list as [Any]: list.allSatisfy { isShallow($0, levels: levels - 1) }
        case let dictionary as [String: Any]: dictionary.values.allSatisfy { isShallow($0, levels: levels - 1) }
        default: true
        }
    }
}
