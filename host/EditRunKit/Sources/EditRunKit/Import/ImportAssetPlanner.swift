import Foundation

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
    let sourceNames: [String]

    func plan(_ candidates: [Candidate]) -> Outcome {
        var outcome = Outcome()
        for candidate in candidates.sorted(by: { $0.path < $1.path }) {
            let accepted = outcome.files.map(\.name)
            guard let name = name(for: candidate, accepted: accepted) else {
                outcome.skips.append(.init(path: candidate.path, reason: .invalidName))
                continue
            }
            outcome.files.append(.init(name: name, path: candidate.path))
            if !candidate.keepsFolders { outcome.outsideResources += 1 }
            let expected = candidate.keepsFolders ? candidate.desired : ImportNames.lastComponent(candidate.desired)
            if name != expected { outcome.renames.append(.init(from: candidate.path, to: name)) }
        }
        return outcome
    }

    /// The kept path when it is valid and free, else a collision-safe name at the top of `Assets/`.
    private func name(for candidate: Candidate, accepted: [String]) -> String? {
        if candidate.keepsFolders, let kept = validated(candidate.desired, accepted: accepted) { return kept }
        let topLevel = Set(accepted.map { ($0.split(separator: "/").first.map(String.init) ?? $0).lowercased() })
        let flat = ImportNames.unique([ImportNames.assetName(ImportNames.lastComponent(candidate.desired))], taken: topLevel,
                                      maxLength: AssetName.maxLength)
        return validated(flat, accepted: accepted)
    }

    private func validated(_ path: String, accepted: [String]) -> String? {
        guard case .success(let valid) = AssetPath.validate(path, existingFiles: accepted, existingFolders: [],
                                                            swiftFiles: sourceNames, executableName: nil),
              !valid.isOverwrite else { return nil }
        return valid.name
    }
}
