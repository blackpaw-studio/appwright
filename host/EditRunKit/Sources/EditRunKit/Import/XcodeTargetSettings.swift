import Foundation

/// Which Info.plist a `project.pbxproj` gives its targets. The file is untrusted: only a fixed path through its object
/// graph is followed (so a cyclic graph can't loop), and the lists on that path are cut short.
struct XcodeTargetSettings: Equatable {
    static let maxBytes = 8 << 20
    private static let maxTargets = 100
    private static let maxConfigurations = 20
    /// Longer paths and names are ignored, so filling variables in can't grow them without bound.
    private static let maxPathBytes = 1_024
    private static let maxNameBytes = 255
    /// SDKs whose application targets aren't the iPhone or iPad app.
    private static let otherPlatforms = ["macosx", "watch", "appletv", "xr"]

    /// The first iOS application target's `INFOPLIST_FILE`, from its default configuration, with the variables that
    /// can be known from the file filled in.
    let appInfoPlist: String?
    /// Every other target's `INFOPLIST_FILE`: extensions, tests and further apps.
    let otherInfoPlists: [String]
    /// The folder the paths start from, relative to the one holding the `.xcodeproj`.
    let projectDirectory: String

    init?(pbxproj data: Data, projectName: String) {
        guard data.count <= Self.maxBytes, !data.starts(with: Data("bplist".utf8)),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let objects = root["objects"] as? [String: Any], let rootID = root["rootObject"] as? String,
              let project = objects[rootID] as? [String: Any], let targetIDs = project["targets"] as? [Any] else { return nil }

        func object(_ id: Any?) -> [String: Any]? { (id as? String).flatMap { objects[$0] as? [String: Any] } }
        /// A list's configurations as (name, build settings), the default one first.
        func configurations(_ listID: Any?) -> [[String: Any]] {
            let list = object(listID)
            let all = ((list?["buildConfigurations"] as? [Any]) ?? []).prefix(Self.maxConfigurations).compactMap { object($0) }
            let chosen = list?["defaultConfigurationName"] as? String
            return all.filter { $0["name"] as? String == chosen } + all.filter { $0["name"] as? String != chosen }
        }
        func settings(_ configuration: [String: Any]?) -> [String: Any] { configuration?["buildSettings"] as? [String: Any] ?? [:] }

        let projectSettings = settings(configurations(project["buildConfigurationList"]).first)
        var app: String?
        var foundApp = false
        var others: [String] = []
        for target in targetIDs.prefix(Self.maxTargets).compactMap({ object($0) }) {
            let configs = configurations(target["buildConfigurationList"]).map(settings)
            func effective(_ key: String) -> Any? { configs.first?[key] ?? projectSettings[key] }
            let sdk = (effective("SDKROOT") as? String ?? "").lowercased()
            let name = (target["name"] as? String).flatMap { $0.utf8.count <= Self.maxNameBytes ? $0 : nil } ?? ""
            func filled(_ value: Any?) -> String? {
                guard var path = value as? String, !path.isEmpty, path.utf8.count <= Self.maxPathBytes else { return nil }
                for (variable, text) in [("SRCROOT", "."), ("PROJECT_DIR", "."), ("TARGET_NAME", name), ("PROJECT_NAME", projectName)] {
                    path = path.replacingOccurrences(of: "$(\(variable))", with: text).replacingOccurrences(of: "${\(variable)}", with: text)
                }
                return path
            }
            if !foundApp, target["productType"] as? String == "com.apple.product-type.application",
               !Self.otherPlatforms.contains(where: sdk.hasPrefix) {
                foundApp = true
                app = filled(effective("INFOPLIST_FILE"))
            } else {
                others += configs.compactMap { filled($0["INFOPLIST_FILE"]) }
            }
        }
        appInfoPlist = app
        otherInfoPlists = others
        projectDirectory = project["projectDirPath"] as? String ?? ""
    }

    /// The tree path `setting` means from the folder `base`, or nil when it is absolute, still holds a variable or
    /// climbs out of the tree. Only ever compared with the tree's own paths.
    static func treePath(_ setting: String, from base: [String]) -> String? {
        guard !setting.hasPrefix("/"), !setting.contains("$") else { return nil }
        var components = base
        for part in setting.split(separator: "/") where part != "." {
            if part != ".." { components.append(String(part)); continue }
            guard !components.isEmpty else { return nil }
            components.removeLast()
        }
        return components.joined(separator: "/")
    }
}
