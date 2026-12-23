import AgentKit
import Foundation

/// A project's `Info.plist`, checked and ready to merge.
public struct ProjectInfoPlist {
    /// The project's keys without the protected ones.
    public let values: [String: Any]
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

        var format = PropertyListSerialization.PropertyListFormat.xml
        let root: Any
        do { root = try PropertyListSerialization.propertyList(from: data, format: &format) } catch { throw .malformed(by: error) }
        guard format == .xml else { throw .notXML }
        guard let dictionary = root as? [String: Any] else { throw .notADictionary }
        guard isShallow(dictionary, levels: maxDepth) else { throw .tooLarge }

        let lines = InfoPlistKeyLines.scan(text)
        let protected = dictionary.keys
            .compactMap { key in protectedName(of: key).map { (key: key, name: $0, line: lines[key]) } }
            .sorted { ($0.line ?? 0, $0.key) < ($1.line ?? 0, $1.key) }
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
        return ProjectInfoPlist(values: values, warnings: warnings)
    }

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

/// Where each key of the top-level dictionary is. `PropertyListSerialization` doesn't say, and a nested dictionary or a
/// comment can hold the same `<key>`.
enum InfoPlistKeyLines {
    private static let token = try! NSRegularExpression(
        pattern: #"<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<key[^>]*>([^<]*)</key\s*>|<(/?)(?:dict|array)\b[^>]*?(/?)>"#)

    /// For text that has already parsed. A key given twice has its last line, the one whose value counts. A key spelled with
    /// character escapes isn't found.
    static func scan(_ text: String) -> [String: Int] {
        let source = text as NSString
        var lines: [String: Int] = [:]
        var depth = 0
        var line = 1
        var counted = 0
        token.enumerateMatches(in: text, range: NSRange(location: 0, length: source.length)) { match, _, stop in
            guard let match else { return }
            let key = match.range(at: 1), slash = match.range(at: 2), selfClosing = match.range(at: 3)
            if key.location != NSNotFound {
                guard depth == 1 else { return }
                line += newlines(in: source, from: counted, to: match.range.location)
                counted = match.range.location
                lines[source.substring(with: key)] = line
            } else if slash.location != NSNotFound {
                if slash.length > 0 { depth -= 1 } else if selfClosing.length == 0 { depth += 1 }
                // The parser ignores whatever follows the root value, so it can be anything.
                if depth <= 0 { stop.pointee = true }
            }
        }
        return lines
    }

    /// Counted like the parser: CR, LF and CRLF each end one line.
    private static func newlines(in source: NSString, from start: Int, to end: Int) -> Int {
        let cr = UInt16(13), lf = UInt16(10)
        return (start..<end).count { index in
            let unit = source.character(at: index)
            return unit == lf ? index == 0 || source.character(at: index - 1) != cr : unit == cr
        }
    }
}
