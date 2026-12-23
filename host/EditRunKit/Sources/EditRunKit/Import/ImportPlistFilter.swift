import Foundation

/// What an imported Info.plist or entitlements file keeps. The files come from anyone's repo, so only XML is read,
/// sizes and nesting are bounded, and whatever can't be understood leaves the whole file out.
enum ImportPlistFilter {
    enum Outcome: Equatable {
        case unusable(ImportReport.SkipReason)
        /// `data` is the XML to write, or nil when no key is left.
        case filtered(Data?, dropped: [ImportReport.DroppedKey])
    }

    /// The Info.plist keys Appwright sets itself (the spec's protected list): never taken from an imported file.
    static let protectedKeys: Set<String> = [
        "CFBundleIdentifier", "CFBundleExecutable", "CFBundlePackageType", "CFBundleSupportedPlatforms", "MinimumOSVersion",
        "CFBundleVersion", "CFBundleIcons", "CFBundleIcons~ipad", "CFBundleIconFiles",
    ]
    /// Keys naming a storyboard. Storyboards don't come along, and naming a missing one stops the app at launch.
    static let storyboardKeys: Set<String> = [
        "UIMainStoryboardFile", "UIMainStoryboardFile~ipad", "UIMainStoryboardFile~iphone", "NSMainStoryboardFile",
        "UILaunchStoryboardName", "UILaunchStoryboardName~ipad", "UILaunchStoryboardName~iphone", "UISceneStoryboardFile",
    ]
    static let maxDepth = 32
    /// Reported key paths are cut here, so a hostile key can't fill the report.
    static let maxKeyPathLength = 200

    /// The root dictionary of an XML plist; nil for anything else. Binary plists are refused before they are parsed.
    static func dictionary(_ data: Data) -> [String: Any]? {
        guard !data.starts(with: Data("bplist".utf8)) else { return nil }
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: &format), format == .xml else { return nil }
        return root as? [String: Any]
    }

    /// `onWork` is told the size of every key path built and string scanned.
    static func filter(_ data: Data, as file: ProjectRootFile, onWork: (Int) -> Void = { _ in }) -> Outcome {
        guard data.count <= file.maxBytes else { return .unusable(.tooLarge(limit: file.maxBytes)) }
        guard let root = dictionary(data), depth(of: root, limit: maxDepth) <= maxDepth else { return .unusable(.invalidContents) }
        var dropped: [ImportReport.DroppedKey] = []
        func drop(_ path: String, _ reason: ImportReport.KeyDropReason) {
            dropped.append(.init(file: file, key: path, reason: reason))
        }
        /// A path is cut as it grows: a huge key over many values would otherwise be copied once for each.
        func path(_ parent: String, _ part: String) -> String {
            let path = cut(parent + part)
            onWork(path.utf8.count)
            return path
        }
        func isReference(_ text: String) -> Bool {
            onWork(text.utf8.count)
            return refersToBuildSetting(text)
        }
        /// The value without what can't come along, or nil when nothing of it can. `keys` leads to it, nil for an index.
        func kept(_ value: Any, at parent: String, _ keys: [String?]) -> Any? {
            switch value {
            case let text as String:
                guard !isReference(text) else { drop(parent, .buildSetting); return nil }
                return text
            case let list as [Any]:
                let items = list.enumerated().compactMap { kept($0.element, at: path(parent, "[\($0.offset)]"), keys + [nil]) }
                return items.isEmpty && !list.isEmpty ? nil : items
            case let nested as [String: Any]:
                let entries = entries(of: nested, at: parent, keys)
                if file == .infoPlist, let field = requiredFields(at: keys).first(where: { nested[$0] != nil && entries[$0] == nil }) {
                    drop(parent, .missingRequired(field))
                    return nil
                }
                return entries.isEmpty && !nested.isEmpty ? nil : entries
            default:
                return value
            }
        }
        func entries(of dictionary: [String: Any], at parent: String, _ keys: [String?]) -> [String: Any] {
            dictionary.keys.sorted().reduce(into: [:]) { result, key in
                let child = path(keys.isEmpty ? "" : parent + ".", cut(key))
                if file == .infoPlist, keys.isEmpty, protectedKeys.contains(key) { return drop(child, .setByAppwright) }
                if file == .infoPlist, storyboardKeys.contains(key) { return drop(child, .storyboard) }
                if isReference(key) { return drop(child, .buildSetting) }
                if let value = dictionary[key].flatMap({ kept($0, at: child, keys + [key]) }) { result[key] = value }
            }
        }
        let result = entries(of: root, at: "", [])
        guard !result.isEmpty else { return .filtered(nil, dropped: dropped) }
        // Read back: a string XML can't carry (a control character) would otherwise be written as a broken file.
        guard let xml = try? PropertyListSerialization.data(fromPropertyList: result, format: .xml, options: 0),
              dictionary(xml) != nil else { return .unusable(.invalidContents) }
        guard xml.count <= file.maxBytes else { return .unusable(.tooLarge(limit: file.maxBytes)) }
        return .filtered(xml, dropped: dropped)
    }

    /// The fields an entry of a structured Info.plist key is useless without. Apple requires them, except that a URL
    /// type with no scheme and a document type with no content type are allowed but match nothing.
    private static func requiredFields(at keys: [String?]) -> [String] {
        // `Key~ipad` is shaped like `Key`.
        let top = keys.first.flatMap { $0 }.map { String($0.prefix { $0 != "~" }) }
        guard keys.count >= 2, keys[keys.count - 1] == nil else { return [] }
        if keys.count == 4, top == "UIApplicationSceneManifest", keys[1] == "UISceneConfigurations" {
            return ["UISceneDelegateClassName"]
        }
        guard keys.count == 2 else { return [] }
        return switch top {
        case "UIApplicationShortcutItems": ["UIApplicationShortcutItemType", "UIApplicationShortcutItemTitle"]
        case "CFBundleURLTypes": ["CFBundleURLSchemes"]
        case "CFBundleDocumentTypes": ["CFBundleTypeName", "LSItemContentTypes"]
        case "UTExportedTypeDeclarations", "UTImportedTypeDeclarations": ["UTTypeIdentifier"]
        default: []
        }
    }

    /// The first `maxKeyPathLength` scalars: a count of characters wouldn't bound a run of combining marks.
    private static func cut(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(maxKeyPathLength)))
    }

    /// `$(NAME)` or `${NAME}`, which only Xcode can fill in. One pass over the bytes.
    private static func refersToBuildSetting(_ text: String) -> Bool {
        var afterDollar = false
        for byte in text.utf8 {
            if afterDollar, byte == UInt8(ascii: "(") || byte == UInt8(ascii: "{") { return true }
            afterDollar = byte == UInt8(ascii: "$")
        }
        return false
    }

    /// How deeply containers nest, counting no further than one past `limit`.
    private static func depth(of value: Any, limit: Int) -> Int {
        let children: [Any]
        switch value {
        case let list as [Any]: children = list
        case let dictionary as [String: Any]: children = Array(dictionary.values)
        default: return 0
        }
        guard limit > 0 else { return 1 }
        return 1 + (children.lazy.map { depth(of: $0, limit: limit - 1) }.max() ?? 0)
    }
}
