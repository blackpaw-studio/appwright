import Foundation

public enum PreviewSnapshotError: Error, Equatable, LocalizedError {
    case fileMissing(String)
    /// The file has no `#Preview` with this index (any more).
    case previewMissing(file: String)
    /// Code that mustn't reach the compiler (`MacroTraps`); these are its compile errors.
    case halfTyped([Diagnostic])

    public var errorDescription: String? {
        switch self {
        case .fileMissing(let file): "\(file) isn't in this project."
        case .previewMissing(let file): "The preview isn't in \(file) any more."
        case .halfTyped(let errors): errors.first?.message
        }
    }
}

enum PreviewSnapshot {
    /// Rewrites `file`'s copy among `snapshot` in place and returns the generated main, written to `directory`.
    static func prepare(_ snapshot: [URL], file: String, index: Int, in directory: URL) throws -> URL {
        let target = directory.appendingPathComponent(file)
        guard snapshot.contains(where: { $0.path == target.path }) else { throw PreviewSnapshotError.fileMissing(file) }
        // Before the scan: it drops a preview that isn't closed, which would read as a missing one or shift the indices.
        let halfTyped = try snapshot.flatMap {
            try MacroTraps.scan(String(contentsOf: $0, encoding: .utf8), file: String($0.path.dropFirst(directory.path.count + 1)))
        }
        guard halfTyped.isEmpty else { throw PreviewSnapshotError.halfTyped(halfTyped) }
        let source = try String(contentsOf: target, encoding: .utf8)
        let blocks = PreviewScanner.scan(source)
        guard blocks.indices.contains(index) else { throw PreviewSnapshotError.previewMissing(file: file) }
        try PreviewRewriter.rewrite(source, blocks: blocks).write(to: target, atomically: true, encoding: .utf8)
        let main = directory.appendingPathComponent(BuildMode.previewMainFileName)
        try GuestPreviewMain.source(index: index).write(to: main, atomically: true, encoding: .utf8)
        return main
    }
}
