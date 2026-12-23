import Foundation

/// What an export embeds from a project's `App.entitlements`, and what it leaves out.
public struct EntitlementsPlan: Equatable, Sendable {
    public enum DropReason: Equatable, Sendable {
        /// `get-task-allow`: whoever signs the app decides whether it can be debugged.
        case signerDecides
        /// Only Apple's own software gets it.
        case appleOnly
        /// A number, date or data somewhere in the value, or lists nested deeper than any real entitlement.
        case unsupportedValue
        /// Text the on-device signer would write differently into its two copies of the entitlements.
        case unsupportedCharacters
        /// A key, here or nested, that the on-device signer can't write a correct length for.
        case keyTooLong
    }

    public struct Dropped: Equatable, Sendable {
        public let key: String
        public let reason: DropReason
        public init(key: String, reason: DropReason) { self.key = key; self.reason = reason }
    }

    /// Canonical XML to embed; nil when no key is left.
    public let kept: Data?
    /// Sorted by key.
    public let dropped: [Dropped]
}

public enum EntitlementsError: Error, Equatable, LocalizedError {
    case malformed
    case notADictionary
    case tooLarge
    /// One `UntrustedPlist` refuses, at any depth.
    case unusableKey

    /// A phrase without a full stop, for "Couldn't export: …".
    public var errorDescription: String? {
        let file = ProjectRootFile.entitlements.rawValue
        return switch self {
        case .malformed: String(localized: "\(file) isn't a valid XML property list", bundle: .module, comment: "The value is a file name")
        case .notADictionary: String(localized: "\(file) must have a dictionary at its top level", bundle: .module, comment: "The value is a file name")
        case .tooLarge: String(localized: "\(file) has too many entitlements to embed in an app", bundle: .module, comment: "The value is a file name")
        case .unusableKey: String(localized: "\(file) has a key that is longer than \(String(UntrustedText.maxLength)) characters or has too many combining marks in a row", bundle: .module, comment: "The values are a file name and a number")
        }
    }
}

/// Decides which of a project's entitlements an export embeds. The result goes to ZSign, C++ that runs in this process
/// and asserts or miscounts on input it doesn't expect, so this is an allowlist: only booleans, plain text, arrays and
/// dictionaries pass, whatever the key.
public enum EntitlementsPolicy {
    /// ZSign makes room for 16 KB of signature besides the page hashes, for the XML, its DER copy (never longer than the
    /// XML) and about 1 KB of headers.
    static let maxEmbeddedBytes = 7 * 1_024
    /// Real entitlements are at most a list in a dictionary. ZSign recurses once per level.
    static let maxDepth = 8
    /// ZSign counts one byte for the length of every key when it writes the length of a dictionary entry, and DER needs a
    /// second one from 128 bytes.
    static let maxKeyBytes = 127

    private static let signerKeys: Set<String> = ["get-task-allow"]
    private static let appleKeys: Set<String> = ["platform-application"]
    private static let applePrefix = "com.apple.private."

    /// Every key in the file, before the policy.
    static func parse(_ data: Data) throws(EntitlementsError) -> [String: Any] {
        guard !UntrustedPlist.isBinary(data) else { throw .malformed }
        let root: Any, format: PropertyListSerialization.PropertyListFormat
        do { (root, format) = try UntrustedPlist.read(data) } catch is UntrustedPlist.UnusableKey { throw .unusableKey } catch { throw .malformed }
        guard format == .xml else { throw .malformed }
        guard let entitlements = root as? [String: Any] else { throw .notADictionary }
        return entitlements
    }

    public static func plan(_ data: Data) throws(EntitlementsError) -> EntitlementsPlan {
        let entitlements = try parse(data)
        let dropped = entitlements
            .compactMap { key, value in dropReason(key: key, value: value).map { EntitlementsPlan.Dropped(key: key, reason: $0) } }
            .sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }  // `<` normalizes, which is slow on hostile keys
        let droppedKeys = Set(dropped.map(\.key))
        let kept = entitlements.filter { !droppedKeys.contains($0.key) }
        guard !kept.isEmpty else { return EntitlementsPlan(kept: nil, dropped: dropped) }
        guard let xml = try? PropertyListSerialization.data(fromPropertyList: kept, format: .xml, options: 0) else { throw .malformed }
        guard xml.count <= maxEmbeddedBytes else { throw .tooLarge }
        return EntitlementsPlan(kept: xml, dropped: dropped)
    }

    private static func dropReason(key: String, value: Any) -> EntitlementsPlan.DropReason? {
        if signerKeys.contains(key) { return .signerDecides }
        if appleKeys.contains(key) || key.hasPrefix(applePrefix) { return .appleOnly }
        return problem(inKey: key) ?? problem(in: value, depth: 1)
    }

    private static func problem(in value: Any, depth: Int) -> EntitlementsPlan.DropReason? {
        guard depth <= maxDepth else { return .unsupportedValue }
        switch value {
        case let text as String:
            return isPlain(text) ? nil : .unsupportedCharacters
        case let list as [Any]:
            return list.lazy.compactMap { problem(in: $0, depth: depth + 1) }.first
        case let dictionary as [String: Any]:
            if let keyProblem = dictionary.keys.lazy.compactMap(problem(inKey:)).first { return keyProblem }
            return dictionary.values.lazy.compactMap { problem(in: $0, depth: depth + 1) }.first
        default:
            // A number bridges to Bool as well, so ask what the plist held.
            return CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() ? nil : .unsupportedValue
        }
    }

    private static func problem(inKey key: String) -> EntitlementsPlan.DropReason? {
        guard !key.isEmpty, isPlain(key) else { return .unsupportedCharacters }
        return key.utf8.count > maxKeyBytes ? .keyTooLong : nil
    }

    /// ZSign copies text into the DER form without decoding XML escapes and without line breaks or tabs, so the two
    /// copies would disagree. No real entitlement has any of these.
    private static func isPlain(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { !"&<>".unicodeScalars.contains($0) && $0.properties.generalCategory != .control }
    }
}
