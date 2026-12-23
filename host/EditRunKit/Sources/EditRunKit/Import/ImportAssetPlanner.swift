import Foundation
import AgentKit

/// Decides which tree files become assets and under which names.
struct ImportAssetPlanner {
    struct Candidate {
        let path: String
        let size: Int
        /// The path under `Assets/` the file asks for.
        let desired: String
        /// True when the file sat under `Resources/` or `Assets/`, so its folders are kept when valid.
        let keepsFolders: Bool
    }

    struct Outcome {
        var files: [ImportPlan.File] = []
        var renames: [ImportReport.Rename] = []
        var skips: [ImportReport.Skip] = []
        var outsideResources = 0
    }

    let tree: ImportTree
    let limits: ImportMapper.Limits

    /// Limits and contents are checked in path order, files under `Resources/` or `Assets/` first so they claim the
    /// quota before loose files; then files that keep their folders are named first, so a kept path always wins over
    /// a flattened one.
    func plan(_ candidates: [Candidate]) -> Outcome {
        var outcome = Outcome()
        var admitted: [Candidate] = []
        var total = 0
        let ordered = candidates.filter(\.keepsFolders).sorted { $0.path < $1.path }
            + candidates.filter { !$0.keepsFolders }.sorted { $0.path < $1.path }
        for candidate in ordered {
            if let reason = problem(with: candidate, total: total) {
                outcome.skips.append(.init(path: candidate.path, reason: reason))
                continue
            }
            total += candidate.size
            admitted.append(candidate)
        }
        var accepted = AcceptedAssets()
        /// Names at the top of `Assets/`, folders included.
        var topLevel = UniqueNames(maxLength: AssetName.maxLength)
        func accept(_ name: String, from candidate: Candidate) {
            accepted.insert(name)
            topLevel.insert(name.split(separator: "/").first.map(String.init) ?? name)
            outcome.files.append(.init(name: name, path: candidate.path))
        }
        var flattened: [Candidate] = []
        for candidate in admitted {
            guard candidate.keepsFolders, let kept = accepted.validated(candidate.desired) else {
                flattened.append(candidate)
                continue
            }
            accept(kept, from: candidate)
        }
        for candidate in flattened {
            let original = ImportNames.lastComponent(candidate.desired)
            guard let sanitized = ImportNames.assetName(original), let name = accepted.validated(topLevel.free([sanitized])) else {
                outcome.skips.append(.init(path: candidate.path, reason: .invalidName))
                continue
            }
            accept(name, from: candidate)
            if !candidate.keepsFolders { outcome.outsideResources += 1 }
            if candidate.keepsFolders || name != original { outcome.renames.append(.init(from: candidate.path, to: name)) }
        }
        return outcome
    }

    private func problem(with candidate: Candidate, total: Int) -> ImportReport.SkipReason? {
        if candidate.size > limits.fileBytes { return .tooLarge(limit: limits.fileBytes) }
        if total + candidate.size > limits.projectBytes { return .overQuota(limit: limits.projectBytes) }
        guard let data = try? tree.read(candidate.path) else { return .unreadable }
        let ext = AssetName.fileExtension(of: candidate.desired)
        guard MagicBytes.matches(extension: ext, prefix: data.prefix(MagicBytes.prefixLength)) else {
            return .wrongContents(expected: MagicBytes.expectation(extension: ext))
        }
        return nil
    }
}

/// The asset paths accepted so far, indexed so that `AssetPath.validate` is only shown the ones a new path can meet: it goes
/// through all it is given, for every path.
struct AcceptedAssets {
    /// One accepted file that is at, or below, each path. Lowercased is enough to tell paths apart: an accepted path is ASCII.
    private var fileByPath: [String: String] = [:]

    mutating func insert(_ path: String) {
        for prefix in Self.prefixes(of: path) where fileByPath[prefix] == nil { fileByPath[prefix] = path }
    }

    /// `path` as it can be stored, or nil when it isn't an asset path or is taken.
    func validated(_ path: String) -> String? {
        // No source can clash: its name ends in `.swift`, which no asset's does.
        guard case .success(let valid) = AssetPath.validate(path, existingFiles: neighbours(of: path), existingFolders: [],
                                                            swiftFiles: [], executableName: nil),
              !valid.isOverwrite else { return nil }
        return valid.name
    }

    /// The accepted files that decide about `path`: at most one for it and one for each folder it is in.
    func neighbours(of path: String) -> [String] { Self.prefixes(of: path).compactMap { fileByPath[$0] } }

    /// `a`, `a/b` and `a/b/c.png`. A path of more parts than any asset has is refused whatever is accepted.
    private static func prefixes(of path: String) -> [String] {
        let parts = path.lowercased().split(separator: "/")
        guard parts.count <= AssetPath.maxDepth else { return [] }
        return parts.indices.map { parts[...$0].joined(separator: "/") }
    }
}
