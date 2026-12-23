import Foundation

/// The project's `Info.plist` as the Info screen edits it.
public struct InfoPlistDocument: ProjectRootDocument {
    public static let file = ProjectRootFile.infoPlist
    public let values: [String: Any]

    public init(values: [String: Any]) { self.values = values }

    /// Refuses exactly what a build refuses.
    public init(parsing data: Data) throws { self.init(values: try InfoPlistMerge.parse(data).allValues) }

    // MARK: Usage strings

    /// By key, with the text iOS shows when the app asks for the permission. An empty one counts as not set.
    public var usageDescriptions: [String: String] { ExportPlist.usageDescriptions(from: values) }

    /// Without any text the key goes away. Line breaks stay; other control characters, which a paste can bring, aren't text.
    public func settingUsage(_ text: String?, for permission: UsagePermission) -> Self {
        let printable = String(String.UnicodeScalarView((text ?? "").unicodeScalars.filter { $0 == "\n" || $0.properties.generalCategory != .control }))
        let trimmed = printable.trimmingCharacters(in: .whitespacesAndNewlines)
        return setting(permission.key, to: trimmed.isEmpty ? nil : trimmed)
    }

    // MARK: Version

    private static let versionKey = "CFBundleShortVersionString"
    /// What an app has when the project doesn't say.
    public static let defaultMarketingVersion = "1.0"

    public var marketingVersion: String? { values[Self.versionKey] as? String }

    /// Empty text removes the key.
    public func settingMarketingVersion(_ text: String) throws(ProjectRootEditError) -> Self {
        let version = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty else { return setting(Self.versionKey, to: nil) }
        guard version.wholeMatch(of: #/[0-9]{1,9}(\.[0-9]{1,9}){0,2}/#) != nil else { throw .invalidVersion }
        return setting(Self.versionKey, to: version)
    }

    /// For a field that saves with every keystroke: the typed version, or `original` as it was while the text isn't one.
    /// Never removes the key: it may be the last one, and the file would go in the middle of typing.
    public func typingMarketingVersion(_ text: String, over original: String?) -> Self {
        if let typed = try? settingMarketingVersion(text), typed.marketingVersion != nil { return typed }
        return original.map { setting(Self.versionKey, to: $0) } ?? self
    }

    /// When the typing is done: empty text removes the key, and text that isn't a version leaves `original`.
    public func enteringMarketingVersion(_ text: String, over original: String?) -> Self {
        (try? settingMarketingVersion(text)) ?? setting(Self.versionKey, to: original)
    }

    // MARK: Orientations

    /// The ones the file lists for this device, in its order; nil when it doesn't say.
    public func orientations(for device: OrientationDevice) -> [AppOrientation]? {
        let known = (values[key(for: device)] as? [String] ?? []).compactMap(AppOrientation.init)
        return known.isEmpty ? nil : known
    }

    /// iPad uses the iPhone's list when the file has only that one.
    public var padFollowsPhone: Bool { orientations(for: .pad) == nil && !(values[Self.orientationsKey] as? [String] ?? []).isEmpty }

    /// Nil or an empty set removes the list. Those already listed keep their order, because iOS launches in the first.
    public func settingOrientations(_ orientations: Set<AppOrientation>?, for device: OrientationDevice) -> Self {
        let key = key(for: device)
        guard let orientations, !orientations.isEmpty else { return setting(key, to: nil) }
        let listed = (values[key] as? [String] ?? []).filter { AppOrientation(rawValue: $0).map(orientations.contains) ?? true }
        let added = AppOrientation.allCases.filter { orientations.contains($0) && !listed.contains($0.rawValue) }
        return setting(key, to: listed + added.map(\.rawValue))
    }

    private static let orientationsKey = "UISupportedInterfaceOrientations"

    /// iOS reads a device's own key in place of the plain one, which is what Xcode writes for iPhone.
    private func key(for device: OrientationDevice) -> String {
        let phoneKey = Self.orientationsKey + "~iphone"
        return switch device {
        case .phone: values[phoneKey] == nil ? Self.orientationsKey : phoneKey
        case .pad: Self.orientationsKey + "~ipad"
        }
    }
}

public enum OrientationDevice: CaseIterable, Sendable { case phone, pad }

/// Raw values are the ones Info.plist uses.
public enum AppOrientation: String, CaseIterable, Sendable {
    case portrait = "UIInterfaceOrientationPortrait"
    case upsideDown = "UIInterfaceOrientationPortraitUpsideDown"
    case landscapeLeft = "UIInterfaceOrientationLandscapeLeft"
    case landscapeRight = "UIInterfaceOrientationLandscapeRight"

    public var title: String {
        switch self {
        case .portrait: String(localized: "Portrait", bundle: .module, comment: "A screen orientation")
        case .upsideDown: String(localized: "Upside Down", bundle: .module, comment: "A screen orientation")
        case .landscapeLeft: String(localized: "Landscape Left", bundle: .module, comment: "A screen orientation")
        case .landscapeRight: String(localized: "Landscape Right", bundle: .module, comment: "A screen orientation")
        }
    }
}
