import Foundation

/// Which Info.plist and entitlements a `project.pbxproj` gives its targets. The file is untrusted: only a fixed path
/// through its object graph is followed (so a cyclic graph can't loop), the lists on that path are cut short, and
/// nothing is copied out of Foundation before its size is checked, so the walk costs the same however large they are.
struct XcodeTargetSettings: Equatable {
    static let maxBytes = 8 << 20

    /// A target's two settings, as written except for the variables the file itself answers.
    struct Files: Equatable {
        let infoPlist: String?
        let entitlements: String?
    }

    /// The first iOS application target's, from its default configuration; nil when there is no such target.
    let app: Files?
    /// Every other target's `INFOPLIST_FILE` and `CODE_SIGN_ENTITLEMENTS`: extensions, tests and further apps.
    let otherFiles: [String]
    /// The folder the paths start from, relative to the one holding the `.xcodeproj`.
    let projectDirectory: String
    /// The work the walk did: lookups, list entries read and characters copied.
    let steps: Int

    init?(pbxproj data: Data, projectName: String) {
        guard data.count <= Self.maxBytes, !data.starts(with: Data("bplist".utf8)),
              let root = (try? UntrustedPlist.read(data))?.root as? NSDictionary,
              let objects = root["objects"] as? NSDictionary else { return nil }
        var walk = Walk(objects: objects)
        guard let project = walk.object(root["rootObject"]),
              let targets = walk.value("targets", in: project) as? NSArray else { return nil }

        let projectSettings = walk.configurations(walk.value("buildConfigurationList", in: project)).first
        var app: Files?
        var others: [String] = []
        for target in walk.items(targets, limit: Walk.maxTargets).compactMap({ walk.object($0) }) {
            let configurations = walk.configurations(walk.value("buildConfigurationList", in: target))
            let name = walk.text(walk.value("name", in: target), limit: Walk.maxNameLength) ?? ""
            let filledName = PathVariables([("PROJECT_NAME", projectName)]).fill(name) ?? ""
            let variables = PathVariables([("SRCROOT", "."), ("PROJECT_DIR", "."), ("TARGET_NAME", filledName), ("PROJECT_NAME", projectName)])
            /// A path setting with `SRCROOT`, `PROJECT_DIR`, `TARGET_NAME` and `PROJECT_NAME` filled in.
            func path(_ key: String, in settings: NSDictionary?) -> String? {
                guard let path = walk.text(walk.value(key, in: settings), limit: Walk.maxPathLength), !path.isEmpty else { return nil }
                return variables.fill(path)
            }
            /// The default configuration's value, else the project's.
            func effective(_ key: String) -> NSDictionary? {
                walk.value(key, in: configurations.first) != nil ? configurations.first : projectSettings
            }
            if app == nil, walk.isIOSApplication(target, sdkIn: effective("SDKROOT")) {
                app = Files(infoPlist: path("INFOPLIST_FILE", in: effective("INFOPLIST_FILE")),
                            entitlements: path("CODE_SIGN_ENTITLEMENTS", in: effective("CODE_SIGN_ENTITLEMENTS")))
            } else {
                others += configurations.flatMap { settings in
                    ["INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS"].compactMap { path($0, in: settings) }
                }
            }
        }
        self.app = app
        otherFiles = others
        projectDirectory = walk.text(walk.value("projectDirPath", in: project), limit: Walk.maxPathLength) ?? ""
        steps = walk.steps
    }

    /// The tree path `setting` means from the folder `base`, or nil when it is absolute, still holds a variable or
    /// climbs out of the tree. Only ever compared with the tree's own paths.
    static func treePath(_ setting: String, from base: [String]) -> String? {
        guard setting.utf8.first != UInt8(ascii: "/"), !setting.utf8.contains(UInt8(ascii: "$")) else { return nil }
        var components = base
        for part in setting.split(separator: "/") where part != "." {
            if part != ".." { components.append(String(part)); continue }
            guard !components.isEmpty else { return nil }
            components.removeLast()
        }
        return components.joined(separator: "/")
    }

    /// The only ways into the object graph. Each is bounded and counted. The containers stay `NSDictionary` and
    /// `NSArray`: a cast to Swift's would copy all of one on every visit.
    private struct Walk {
        static let maxTargets = 100
        static let maxConfigurations = 20
        /// Longer paths and names are ignored, so filling variables in can't grow them without bound.
        static let maxPathLength = 1_024
        static let maxNameLength = 255
        /// SDKs whose application targets aren't the iPhone or iPad app.
        private static let otherPlatforms = ["macosx", "watch", "appletv", "xr"]

        let objects: NSDictionary
        private(set) var steps = 0

        mutating func value(_ key: String, in dictionary: NSDictionary?) -> Any? {
            steps += 1
            return dictionary?.object(forKey: key)
        }

        /// A string no longer than `limit` that keeps the rule in `UntrustedText`, checked before it is copied.
        mutating func text(_ value: Any?, limit: Int) -> String? {
            steps += 1
            guard let string = value as? NSString, UntrustedText.isUsable(string, maxLength: limit) else { return nil }
            steps += string.length
            return string as String
        }

        mutating func items(_ array: NSArray, limit: Int) -> [Any] {
            let count = min(array.count, limit)
            steps += count
            return (0..<count).map { array.object(at: $0) }
        }

        mutating func object(_ id: Any?) -> NSDictionary? {
            guard let id = text(id, limit: Self.maxNameLength) else { return nil }
            return objects.object(forKey: id) as? NSDictionary
        }

        /// A list's build settings, the default configuration's first.
        mutating func configurations(_ listID: Any?) -> [NSDictionary] {
            let list = object(listID)
            guard let ids = value("buildConfigurations", in: list) as? NSArray else { return [] }
            let chosen = text(value("defaultConfigurationName", in: list), limit: Self.maxNameLength)
            let all = items(ids, limit: Self.maxConfigurations).compactMap { object($0) }.map { configuration in
                (isChosen: chosen != nil && text(value("name", in: configuration), limit: Self.maxNameLength) == chosen,
                 settings: value("buildSettings", in: configuration) as? NSDictionary ?? NSDictionary())
            }
            return (all.filter(\.isChosen) + all.filter { !$0.isChosen }).map(\.settings)
        }

        mutating func isIOSApplication(_ target: NSDictionary, sdkIn settings: NSDictionary?) -> Bool {
            let type = text(value("productType", in: target), limit: Self.maxNameLength)
            let sdk = (text(value("SDKROOT", in: settings), limit: Self.maxNameLength) ?? "").lowercased()
            return type == "com.apple.product-type.application" && !Self.otherPlatforms.contains(where: sdk.hasPrefix)
        }
    }
}

/// Xcode's variables, for filling in a path.
struct PathVariables {
    /// Each variable as it is written, `$(NAME)` and `${NAME}`, and what it stands for.
    private let spellings: [(text: [UInt8], value: [UInt8])]

    init(_ values: [(name: String, value: String)]) {
        spellings = values.flatMap { name, value in
            ["$(\(name))", "${\(name)}"].map { (text: Array($0.utf8), value: Array(value.utf8)) }
        }
    }

    /// `path` with the variables replaced, in one pass. Nil when the result can't be a path in the tree: a name filled in many
    /// times makes it too long, or puts marks next to marks.
    func fill(_ path: String) -> String? {
        let bytes = Array(path.utf8)
        var filled: [UInt8] = []
        var index = 0
        while index < bytes.count, filled.count <= UntrustedText.maxPathBytes {
            if bytes[index] == UInt8(ascii: "$"), let spelling = spellings.first(where: { bytes[index...].starts(with: $0.text) }) {
                filled += spelling.value
                index += spelling.text.count
            } else {
                filled.append(bytes[index])
                index += 1
            }
        }
        let result = String(decoding: filled, as: UTF8.self)
        return UntrustedText.isUsablePath(result) ? result : nil
    }
}
