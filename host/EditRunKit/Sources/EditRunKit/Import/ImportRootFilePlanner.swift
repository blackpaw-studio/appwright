import Foundation
import ImageIO
import AgentKit

/// Finds an Xcode repo's Info.plist, entitlements and app icon, and turns them into the project's root files. A file
/// that can't be used is reported and left out; nothing here fails an import.
struct ImportRootFilePlanner {
    struct Outcome {
        var files: [ProjectRootFile: Data] = [:]
        var carried: [ImportReport.CarriedFile] = []
        var droppedKeys: [ImportReport.DroppedKey] = []
        var skips: [ImportReport.Skip] = []
        var warnings: [ImportReport.Warning] = []
        /// Tree paths dealt with here: neither counted as left out nor imported as assets.
        var handled = Set<String>()
    }

    /// The side of the stored icon, in pixels.
    private static let iconPixels = 1024
    private static let maxProjects = 8
    private static let maxFallbackPlists = 16
    private static let maxIconSets = 16
    private static let maxIconImages = 64
    private static let maxContentsBytes = 64 * 1_024
    private static let extensionKeys = ["NSExtension", "WKWatchKitApp", "WKApplication"]
    private static let extensionFolderSuffixes = ["extension", "widget", "widgets", "intents", "intentsui", "watch app",
                                                  "watchkit app"]

    private let tree: ImportTree
    private let normalizeIcon: @Sendable (Data) throws -> Data
    private let sizes: [String: Int]
    /// The tree's one top folder, which is the project itself.
    private let wrapper: String?

    init(tree: ImportTree, normalizeIcon: @escaping @Sendable (Data) throws -> Data) {
        self.tree = tree
        self.normalizeIcon = normalizeIcon
        sizes = Dictionary(tree.files.map { ($0.path, $0.size) }, uniquingKeysWith: { first, _ in first })
        wrapper = ImportMapper.singleTopFolder(tree)
    }

    func plan() -> Outcome {
        var outcome = Outcome()
        let xcode = xcodePaths()
        if let path = xcode.infoPlist ?? fallbackInfoPlist(except: xcode.others) { addPlist(.infoPlist, from: path, to: &outcome) }
        if let path = xcode.entitlements ?? fallbackEntitlements(except: xcode.others) {
            addPlist(.entitlements, from: path, to: &outcome)
        }
        addIcon(to: &outcome)
        return outcome
    }

    // MARK: Paths

    private func components(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }

    /// The components below the wrapper folder.
    private func inside(_ path: String) -> [String] {
        Array(components(path).dropFirst(wrapper == nil ? 0 : 1))
    }

    /// Outside hidden, test, dependency, build and Xcode's one-item folders.
    private func isEligible(_ path: String) -> Bool {
        let parts = inside(path)
        return !ImportMapper.isExcluded(parts) && !parts.dropLast().contains(where: ImportMapper.isOpaque)
    }

    private func shallowestFirst(_ paths: [String]) -> [String] {
        paths.map { (depth: components($0).count, path: $0) }
            .sorted { ($0.depth, $0.path) < ($1.depth, $1.path) }
            .map(\.path)
    }

    private func read(_ path: String, maxBytes: Int) -> Data? {
        guard let size = sizes[path], size <= maxBytes else { return nil }
        return try? tree.read(path)
    }

    // MARK: Plists

    /// What the repo's Xcode projects say, as tree paths.
    private struct XcodePaths {
        /// The app target's two files.
        var infoPlist: String?
        var entitlements: String?
        /// The files of every other target, which no fallback takes.
        var others = Set<String>()
    }

    /// Both files come from one app target: the first whose `INFOPLIST_FILE` is in the tree, shallowest project first.
    /// With no such target, the first whose `CODE_SIGN_ENTITLEMENTS` is.
    private func xcodePaths() -> XcodePaths {
        let projects = shallowestFirst(tree.files.map(\.path).filter { path in
            let parts = inside(path)
            guard parts.count >= 2, parts[parts.count - 1] == "project.pbxproj",
                  parts[parts.count - 2].lowercased().hasSuffix(".xcodeproj") else { return false }
            return !ImportMapper.isExcluded(parts.dropLast(2) + ["project.pbxproj"])
        })
        var found = XcodePaths()
        var entitlementsAlone: String?
        for project in projects.prefix(Self.maxProjects) {
            let parts = components(project)
            let name = (parts[parts.count - 2] as NSString).deletingPathExtension
            guard let data = read(project, maxBytes: XcodeTargetSettings.maxBytes),
                  let settings = XcodeTargetSettings(pbxproj: data, projectName: name),
                  let folder = XcodeTargetSettings.treePath(settings.projectDirectory, from: Array(parts.dropLast(2))) else { continue }
            let base = components(folder)
            found.others.formUnion(settings.otherFiles.compactMap { XcodeTargetSettings.treePath($0, from: base) })
            /// The setting's file, when the tree has it.
            func file(_ setting: String?) -> String? {
                setting.flatMap { XcodeTargetSettings.treePath($0, from: base) }.flatMap { sizes[$0] == nil ? nil : $0 }
            }
            guard found.infoPlist == nil else { continue }
            if let infoPlist = file(settings.app?.infoPlist) {
                found.infoPlist = infoPlist
                found.entitlements = file(settings.app?.entitlements)
            } else {
                entitlementsAlone = entitlementsAlone ?? file(settings.app?.entitlements)
            }
        }
        if found.infoPlist == nil { found.entitlements = entitlementsAlone }
        return found
    }

    /// Outside test, dependency, extension and watch folders, and not another target's.
    private func couldBeTheApps(_ path: String, except others: Set<String>) -> Bool {
        let folders = inside(path).dropLast().map { $0.lowercased() }
        return isEligible(path) && !others.contains(path)
            && !folders.contains { folder in Self.extensionFolderSuffixes.contains { folder.hasSuffix($0) } }
    }

    /// The shallowest Info.plist that doesn't look like another target's.
    private func fallbackInfoPlist(except others: Set<String>) -> String? {
        let candidates = shallowestFirst(tree.files.map(\.path).filter { path in
            components(path).last?.lowercased() == "info.plist" && couldBeTheApps(path, except: others)
        })
        return candidates.prefix(Self.maxFallbackPlists).first { path in
            let plist = read(path, maxBytes: ProjectRootFile.infoPlist.maxBytes).flatMap(ImportPlistFilter.dictionary)
            return !Self.extensionKeys.contains { plist?[$0] != nil }
        }
    }

    /// The first in path order.
    private func fallbackEntitlements(except others: Set<String>) -> String? {
        tree.files.map(\.path).first { $0.lowercased().hasSuffix(".entitlements") && couldBeTheApps($0, except: others) }
    }

    private func addPlist(_ file: ProjectRootFile, from path: String, to outcome: inout Outcome) {
        outcome.handled.insert(path)
        func skip(_ reason: ImportReport.SkipReason) { outcome.skips.append(.init(path: path, reason: reason)) }
        guard (sizes[path] ?? 0) <= file.maxBytes else { return skip(.tooLarge(limit: file.maxBytes)) }
        guard let data = try? tree.read(path) else { return skip(.unreadable) }
        switch ImportPlistFilter.filter(data, as: file) {
        case .unusable(let reason):
            skip(reason)
        case .filtered(let kept, let dropped):
            outcome.droppedKeys += dropped
            guard let kept else { return }
            outcome.files[file] = kept
            outcome.carried.append(.init(file: file, source: path))
        }
    }

    // MARK: Icon

    /// A root `AppIcon.png`, else the largest default iOS image of an `AppIcon.appiconset`.
    private func addIcon(to outcome: inout Outcome) {
        let root = (wrapper.map { $0 + "/" } ?? "") + ProjectRootFile.appIcon.rawValue
        if sizes[root] != nil {
            outcome.handled.insert(root)
            if carryIcon(root, to: &outcome) { return }
        }
        let images = iconImages()
        let measured = images.prefix(Self.maxIconImages).compactMap { path in pixels(at: path).map { (path: path, size: $0) } }
        // The first of the largest, so ties go to the first set and name.
        guard let largest = measured.reversed().max(by: { $0.size.width * $0.size.height < $1.size.width * $1.size.height }) else {
            if let first = images.first { _ = carryIcon(first, to: &outcome) }
            return
        }
        guard carryIcon(largest.path, to: &outcome) else { return }
        // The rest of the set, and its catalog's own listing, went where the image did.
        let parts = components(largest.path)
        let set = parts.dropLast().joined(separator: "/") + "/"
        outcome.handled.formUnion(sizes.keys.filter { $0.hasPrefix(set) })
        if let catalog = parts.lastIndex(where: { $0.lowercased().hasSuffix(".xcassets") }) {
            outcome.handled.insert(parts[...catalog].joined(separator: "/") + "/Contents.json")
        }
    }

    /// The candidate images of every icon set, shallowest set first.
    private func iconImages() -> [String] {
        let files = tree.files.map(\.path).filter { path in
            let parts = inside(path)
            return parts.count >= 2 && parts[parts.count - 2] == "AppIcon.appiconset" && !ImportMapper.isExcluded(parts)
        }
        let sets = Dictionary(grouping: files) { components($0).dropLast().joined(separator: "/") }
        return shallowestFirst(Array(sets.keys)).prefix(Self.maxIconSets).flatMap { set in
            let images = (sets[set] ?? []).filter { ["png", "jpg", "jpeg"].contains(($0 as NSString).pathExtension.lowercased()) }
            guard let listed = listedIconNames(set + "/Contents.json") else { return images }
            return images.filter { listed.contains(($0 as NSString).lastPathComponent) }
        }
    }

    /// The file names a set's `Contents.json` gives the default iOS icon: no dark or tinted variant, no Mac, watch or TV
    /// one. Nil when the listing names no file at all, so every image in the folder is a candidate.
    private func listedIconNames(_ path: String) -> Set<String>? {
        struct Contents: Decodable {
            struct Image: Decodable {
                struct Appearance: Decodable {}
                let filename: String?
                let idiom: String?
                let platform: String?
                let appearances: [Appearance]?
            }
            let images: [Image]?
        }
        guard let data = read(path, maxBytes: Self.maxContentsBytes), UntrustedText.isUsableJSON(data),
              let images = (try? JSONDecoder().decode(Contents.self, from: data))?.images,
              images.contains(where: { $0.filename != nil }) else { return nil }
        let others = ["mac", "watch", "watch-marketing", "tv", "vision", "macos", "watchos", "tvos", "visionos"]
        return Set(images.filter { image in
            image.appearances == nil && !others.contains(image.idiom ?? "") && !others.contains(image.platform ?? "")
        }.compactMap(\.filename))
    }

    /// Normalizes and keeps the image, or reports why not.
    private func carryIcon(_ path: String, to outcome: inout Outcome) -> Bool {
        let file = ProjectRootFile.appIcon
        func skip(_ reason: ImportReport.SkipReason) -> Bool {
            outcome.skips.append(.init(path: path, reason: reason))
            return false
        }
        guard (sizes[path] ?? 0) <= file.maxBytes else { return skip(.tooLarge(limit: file.maxBytes)) }
        guard let data = try? tree.read(path) else { return skip(.unreadable) }
        guard Self.isIconData(data) else { return skip(.invalidContents) }
        let icon: Data
        do { icon = try normalizeIcon(data) } catch AppIconImageError.tooLarge {
            return skip(.imageTooLarge(side: AppIconImage.Limit.stored.maxDimension))
        } catch { return skip(.invalidContents) }
        guard let original = Self.pixels(of: data) else { return skip(.invalidContents) }
        guard icon.count <= file.maxBytes else { return skip(.tooLarge(limit: file.maxBytes)) }
        if min(original.width, original.height) < Self.iconPixels,
           let stored = Self.pixels(of: icon), min(stored.width, stored.height) >= Self.iconPixels {
            outcome.warnings.append(.iconEnlarged)
        }
        outcome.files[file] = icon
        outcome.carried.append(.init(file: file, source: path))
        return true
    }

    private func pixels(at path: String) -> (width: Int, height: Int)? {
        read(path, maxBytes: ProjectRootFile.appIcon.maxBytes).flatMap(Self.pixels(of:))
    }

    /// A PNG's or JPEG's size from its header; nothing is decoded.
    static func pixels(of data: Data) -> (width: Int, height: Int)? {
        guard isIconData(data), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...100_000).contains(width), (1...100_000).contains(height) else { return nil }
        return (width, height)
    }

    /// PNG or JPEG by its first bytes: what `AppIcon.png` may hold.
    static func isIconData(_ data: Data) -> Bool {
        ["png", "jpg"].contains { MagicBytes.matches(extension: $0, prefix: data.prefix(MagicBytes.prefixLength)) }
    }
}
