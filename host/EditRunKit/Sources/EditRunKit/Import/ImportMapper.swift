import Foundation
import AgentKit

/// Maps an import tree to a project plan and a report. Pure: every read goes through the tree.
public enum ImportMapper {
    /// The asset caps: per file and per project.
    public struct Limits: Equatable, Sendable {
        public let fileBytes: Int
        public let projectBytes: Int
        public init(fileBytes: Int, projectBytes: Int) { self.fileBytes = fileBytes; self.projectBytes = projectBytes }
        public static let standard = Limits(fileBytes: AssetLimits.downloadBytes, projectBytes: AssetLimits.projectBytes)
    }

    static let manifestName = SourceArchive.manifestName
    static let assetsFolder = ProjectAssetStore.folderName
    static let defaultName = String(localized: "Imported Project", bundle: .module)

    public static func map(_ tree: ImportTree, context: ImportContext) -> Result<ImportMapping, ImportError> {
        Result { () throws(ImportError) -> ImportMapping in
            let shared = try shareSource(tree, context: context)
            let mapping = if let shared { shared } else { try bestEffort(tree, context: context) }
            // The entries that never got into the tree: their names broke the rule in `UntrustedText`.
            // These are labels, cut short, so two files can have the same one. Nothing is unpacked from what the archive left
            // out, so no file is in both lists.
            let unusable = (context.unusablePaths + tree.unusablePaths).map { ImportReport.Skip(path: $0, reason: .invalidName) }
            guard !unusable.isEmpty else { return mapping }
            var report = mapping.report
            report.skips = unusable + report.skips
            return ImportMapping(plan: mapping.plan, report: report)
        }
    }

    // MARK: Share Source

    /// The folder holding `project.json` (empty for the root, else `Top/`), when the tree has the Share Source shape.
    static func manifestBase(_ tree: ImportTree) -> String? {
        if tree.contains(manifestName) { return "" }
        guard let top = singleTopFolder(tree) else { return nil }
        return tree.contains("\(top)/\(manifestName)") ? "\(top)/" : nil
    }

    /// The one folder every file sits under, if there is one.
    static func singleTopFolder(_ tree: ImportTree) -> String? {
        let tops = Set(tree.files.map { $0.path.split(separator: "/", maxSplits: 1).count == 2 ? String($0.path.split(separator: "/")[0]) : "" })
        guard tops.count == 1, let top = tops.first, !top.isEmpty else { return nil }
        return top
    }

    private static func shareSource(_ tree: ImportTree, context: ImportContext) throws(ImportError) -> ImportMapping? {
        guard let base = manifestBase(tree),
              let data = try? tree.read(base + manifestName), UntrustedText.isUsableJSON(data),
              let manifest = try? JSONDecoder().decode(SharedProjectManifest.self, from: data),
              manifest.hasManifestMarker else { return nil }
        let relative = tree.files.map { (file: $0, rest: String($0.path.dropFirst(base.count))) }
        let flatSwift = relative.filter { !$0.rest.contains("/") && $0.rest.hasSuffix(ImportNames.swiftSuffix) && !$0.rest.hasPrefix(".") }
        guard !flatSwift.isEmpty else { return nil }

        var report = ImportReport()
        report.warnings += manifest.droppedFields.map(ImportReport.Warning.manifestFieldIgnored)
        let notUTF8 = Set(try nonUTF8Sources(flatSwift.map(\.file), in: tree))
        report.skips += flatSwift.filter { notUTF8.contains($0.file.path) }.map { .init(path: $0.file.path, reason: .invalidContents) }
        let readable = flatSwift.filter { !notUTF8.contains($0.file.path) }
        guard !readable.isEmpty else { throw .noSwiftSources }
        let sources = orderedSources(readable.map { ($0.rest, $0.file.path) }, order: manifest.fileOrder ?? [], report: &report)
        let assetPrefix = assetsFolder + "/"
        let candidates = relative.filter { $0.rest.hasPrefix(assetPrefix) }.map {
            ImportAssetPlanner.Candidate(path: $0.file.path, size: $0.file.size, desired: String($0.rest.dropFirst(assetPrefix.count)),
                                         keepsFolders: true)
        }
        let assets = ImportAssetPlanner(tree: tree, limits: context.limits).plan(candidates)
        report.renames += assets.renames
        report.skips += assets.skips

        let resolved = carried(base + PackagesResolved.fileName, in: tree, report: &report) { data in
            UntrustedText.isUsableJSON(data) && (try? JSONDecoder().decode(PackagesResolved.self, from: data)) != nil ? nil : .invalidContents
        }
        let notes = carried(base + ProjectNotes.fileName, in: tree, report: &report) {
            $0.count > ProjectNotes.maxBytes ? .tooLarge(limit: ProjectNotes.maxBytes) : nil
        }

        let rootFiles = sharedRootFiles(under: base, in: tree, report: &report)

        let testsPrefix = BuildMode.testsFolder + "/"
        let testCandidates = relative.filter { $0.rest.hasPrefix(testsPrefix) }.map { (rest: $0.rest, path: $0.file.path) }
        let tests = testFiles(testCandidates, sources: sources, tree: tree, report: &report)

        let handled = Set(flatSwift.map(\.file.path) + candidates.map(\.path) + testCandidates.map(\.path)
                          + [base + manifestName, base + PackagesResolved.fileName, base + ProjectNotes.fileName]
                          + ProjectRootFile.allCases.map { base + $0.rawValue })
        var skipped = ImportSkipCounter()
        for file in tree.files where !handled.contains(file.path) { skipped.add(file.path) }
        report.skippedByKind = skipped.counts

        let name = manifestName(manifest.name) ?? projectName(tree, context: context)
        let assetNames = assets.files.map(\.name)
        let assetOrder = ordered(assetNames, preferred: manifest.assetOrder ?? [])
        let plan = ImportPlan(
            shape: .shareSource, name: name,
            displayName: manifest.displayName.flatMap(manifestName) ?? name,
            bundleID: manifest.bundleID, icon: manifest.icon, template: manifest.template,
            build: sanitized(manifest.build ?? .default, defaultSDKVersion: context.defaultSDKVersion, report: &report),
            allowedDomains: sanitized(domains: manifest.allowedDomains ?? [], report: &report),
            origin: context.origin ?? manifest.origin,
            sources: sources, assets: assets.files, assetOrder: assetOrder,
            packagesResolved: resolved, notes: notes, packages: [], tests: tests, rootFiles: rootFiles)
        report.sourceCount = sources.count
        report.assetCount = assets.files.count
        return ImportMapping(plan: plan, report: report)
    }

    /// A name from `project.json`, or nil when it is empty or too long.
    private static func manifestName(_ name: String) -> String? {
        UntrustedText.isUsable(name) ? try? ProjectStore.validName(name) : nil
    }

    /// An Appwright project's root files, byte for byte: a half-written plist is still what the author had, and the build
    /// says what is wrong with it. Only what the editor or the icon loader couldn't open is refused.
    private static func sharedRootFiles(under base: String, in tree: ImportTree,
                                        report: inout ImportReport) -> [ProjectRootFile: Data] {
        ProjectRootFile.allCases.reduce(into: [:]) { files, file in
            let path = base + file.rawValue
            guard let size = tree.files.first(where: { $0.path == path })?.size else { return }
            func skip(_ reason: ImportReport.SkipReason) { report.skips.append(.init(path: path, reason: reason)) }
            guard size <= file.maxBytes else { return skip(.tooLarge(limit: file.maxBytes)) }
            guard let data = try? tree.read(path) else { return skip(.unreadable) }
            let usable = file == .appIcon ? ImportRootFilePlanner.isIconData(data) : String(data: data, encoding: .utf8) != nil
            guard usable else { return skip(.invalidContents) }
            files[file] = data
        }
    }

    /// Sources in `order` first, then the rest sorted; invalid or clashing names are sanitized and reported.
    private static func orderedSources(_ files: [(name: String, path: String)], order: [String],
                                       report: inout ImportReport) -> [ImportPlan.File] {
        let byName = Dictionary(files.map { ($0.name, $0.path) }, uniquingKeysWith: { a, _ in a })
        let names = ordered(Array(byName.keys), preferred: order)
        return zip(names, sourceNames(names)).map { name, accepted in
            let path = byName[name]!
            if accepted != name { report.renames.append(.init(from: path, to: accepted)) }
            return .init(name: accepted, path: path)
        }
    }

    /// The `preferred` names that are in `names`, once each, then the rest of `names` sorted.
    static func ordered<Name: Hashable & Comparable>(_ names: [Name], preferred: [Name]) -> [Name] {
        var remaining = Set(names)
        let head = preferred.filter { remaining.remove($0) != nil }
        return head + remaining.sorted()
    }

    /// A project file name for each of `names`, in order: the name itself when it is valid and no earlier one has it
    /// under `key`.
    static func sourceNames(_ names: [String], key: (String) -> String = ImportNames.collisionKey) -> [String] {
        var unique = UniqueNames()
        return names.map { name in
            let own = key(name)
            if !unique.isTaken(key: own), (try? ProjectStore.validateFileName(name, existing: [])) != nil {
                unique.insert(key: own)
                return name
            }
            let fixed = unique.free([ImportNames.sourceName(name)])
            unique.insert(fixed)
            return fixed
        }
    }

    /// `path` when the tree has it and `problem` finds nothing wrong with its bytes; otherwise nil, with a skip when it exists.
    private static func carried(_ path: String, in tree: ImportTree, report: inout ImportReport,
                                problem: (Data) -> ImportReport.SkipReason?) -> String? {
        guard tree.contains(path) else { return nil }
        guard let data = try? tree.read(path) else {
            report.skips.append(.init(path: path, reason: .unreadable))
            return nil
        }
        if let reason = problem(data) {
            report.skips.append(.init(path: path, reason: reason))
            return nil
        }
        return path
    }

    // MARK: Shared

    /// The `Tests/<name>.swift` files a project can hold, from `(rest, path)` pairs where `rest` is the path below the
    /// project root. Anything else under `Tests/` (folders, other names, `..`), a name an app file already has, an `@main`
    /// or bytes that aren't UTF-8 is skipped and reported, by the rules the store applies to a write.
    /// `skipsXCTest` (a repo's best-effort import) also skips an older SwiftPM layout's XCTest scaffolding, which
    /// would break every tests build. `clashes` is asked once, for all the names.
    static func testFiles(_ candidates: [(rest: String, path: String)], sources: [ImportPlan.File], tree: ImportTree,
                          skipsXCTest: Bool = false, report: inout ImportReport,
                          clashes: ([String], [String]) -> [Diagnostic] = TestsRules.nameClashes) -> [ImportPlan.File] {
        var accepted: [ImportPlan.File] = []
        let named = candidates.sorted { $0.rest < $1.rest }.map { candidate in
            (path: candidate.path, name: (try? ProjectPath(candidate.rest)).flatMap { $0.isTest ? $0 : nil })
        }
        let clashing = Set(clashes(sources.map(\.name), named.compactMap(\.name?.path)).compactMap(\.file))
        for candidate in named {
            guard let path = candidate.name, !clashing.contains(path.path) else { report.skips.append(.init(path: candidate.path, reason: .invalidName)); continue }
            guard let data = try? tree.read(candidate.path) else {
                report.skips.append(.init(path: candidate.path, reason: .unreadable)); continue
            }
            if skipsXCTest, let text = String(data: data, encoding: .utf8), isXCTestScaffolding(name: path.fileName, text) {
                report.skips.append(.init(path: candidate.path, reason: .swiftPMTestScaffolding)); continue
            }
            guard let text = String(data: data, encoding: .utf8), UntrustedText.isUsableSource(text), !TestsRules.declaresMain(text) else {
                report.skips.append(.init(path: candidate.path, reason: .invalidContents)); continue
            }
            accepted.append(.init(name: path.path, path: candidate.path))
        }
        return accepted
    }

    /// `LinuxMain.swift`, or a file that imports XCTest (possibly `@testable`), on a line of its own. Words are compared as bytes:
    /// one can be as long as the file.
    static func isXCTestScaffolding(name: String, _ text: String) -> Bool {
        name == "LinuxMain.swift" || text.split(whereSeparator: \.isNewline).contains { line in
            let words = line.split(whereSeparator: \.isWhitespace).lazy.map(\.utf8).filter { !$0.elementsEqual("@testable".utf8) }.prefix(2)
            return Array(words).elementsEqual(["import".utf8, "XCTest".utf8]) { $0.elementsEqual($1) }
        }
    }

    /// Swift files whose bytes aren't UTF-8: the editor and compiler can't use them, so they are skipped and reported.
    static func nonUTF8Sources(_ files: [ImportTree.File], in tree: ImportTree) throws(ImportError) -> [String] {
        var invalid: [String] = []
        for file in files {
            guard let data = try? tree.read(file.path) else { throw .unreadable(file.path) }
            if String(data: data, encoding: .utf8) == nil { invalid.append(file.path) }
        }
        return invalid
    }

    static func projectName(_ tree: ImportTree, context: ImportContext) -> String {
        for candidate in [context.name, singleTopFolder(tree), context.fallbackName].compactMap({ $0 }) {
            if let name = try? ProjectStore.validName(candidate) { return name }
        }
        return defaultName
    }

    /// Settings from an archive, with flags the build would refuse dropped and reported.
    private static func sanitized(_ build: BuildSettings, defaultSDKVersion: String, report: inout ImportReport) -> BuildSettings {
        var kept: [String] = [], dropped: [String] = []
        for flag in build.customFlags {
            let ok = BuildSettings.isValidFlagName(flag) && flag.count <= BuildSettings.maxFlagLength
                && !kept.contains(flag) && kept.count < BuildSettings.maxFlagCount
            if ok { kept.append(flag) } else { dropped.append(flag) }
        }
        if !dropped.isEmpty { report.warnings.append(.invalidFlagsDropped(dropped)) }
        var copy = build
        copy.customFlags = kept
        if !isValidSDKVersion(build.sdkVersion) {
            report.warnings.append(.invalidSDKVersionReplaced(build.sdkVersion, with: defaultSDKVersion))
            copy.sdkVersion = defaultSDKVersion
        }
        return copy
    }

    /// `\d+(\.\d+){0,2}`, ASCII digits only. Whether the version is installed or cataloged is decided at build time.
    static func isValidSDKVersion(_ version: String) -> Bool {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        return (1...3).contains(parts.count) && parts.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }
    }

    private static func sanitized(domains: [String], report: inout ImportReport) -> [String] {
        var kept: [String] = [], dropped: [String] = [], seen = Set<String>()
        for raw in domains {
            guard case .success(let domain) = NetworkDomain.parse(raw) else { dropped.append(raw); continue }
            if seen.insert(domain.value).inserted { kept.append(domain.value) }
        }
        if !dropped.isEmpty { report.warnings.append(.invalidDomainsDropped(dropped)) }
        return kept
    }
}
