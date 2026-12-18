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

/// What a preview build compiles.
public struct PreviewSources: Sendable {
    /// The project's files and the generated main.
    public let urls: [URL]
    /// How the previewed file was changed, to map its diagnostics back.
    public let rewrite: PreviewRewrite
}

enum PreviewSnapshot {
    /// Throws `.halfTyped` when any of `snapshot` (files under `directory`) would crash the compiler or a macro plugin; else returns it.
    @discardableResult
    static func rejectingHalfTyped(_ snapshot: [URL], in directory: URL) throws -> [URL] {
        let halfTyped = try snapshot.flatMap {
            try MacroTraps.scan(String(contentsOf: $0, encoding: .utf8), file: String($0.path.dropFirst(directory.path.count + 1)))
        }
        guard halfTyped.isEmpty else { throw PreviewSnapshotError.halfTyped(halfTyped) }
        return snapshot
    }

    /// Rewrites `file`'s copy among `snapshot` in place and adds the generated main, written to `directory`.
    static func prepare(_ snapshot: [URL], file: String, index: Int, in directory: URL) throws -> PreviewSources {
        let target = directory.appendingPathComponent(file)
        guard snapshot.contains(where: { $0.path == target.path }) else { throw PreviewSnapshotError.fileMissing(file) }
        // Before the scan: it drops a preview that isn't closed, which would read as a missing one or shift the indices.
        try rejectingHalfTyped(snapshot, in: directory)
        let source = try String(contentsOf: target, encoding: .utf8)
        let blocks = PreviewScanner.scan(source)
        guard blocks.indices.contains(index) else { throw PreviewSnapshotError.previewMissing(file: file) }
        let rewrite = PreviewRewriter.rewrite(source, blocks: blocks)
        try rewrite.text.write(to: target, atomically: true, encoding: .utf8)
        let main = directory.appendingPathComponent(ProjectLayout.previewMainFileName)
        try GuestPreviewMain.source(index: index).write(to: main, atomically: true, encoding: .utf8)
        return PreviewSources(urls: snapshot + [main], rewrite: rewrite)
    }
}
