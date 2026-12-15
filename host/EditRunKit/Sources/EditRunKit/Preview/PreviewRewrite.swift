import Foundation

/// A file whose `#Preview` blocks were rewritten, and the way back from its columns to the user's.
/// Lines keep their numbers, but a line gets longer where its preview opens, closes or turns into a view's `body`.
public struct PreviewRewrite: Equatable, Sendable {
    struct Edit: Equatable, Sendable {
        /// UTF-8 offsets into the original.
        let range: Range<Int>
        let text: String
    }

    static let undiagnosableMessage = "failed to produce diagnostic for expression"
    static let notAViewMessage = "This preview doesn't return a view."

    let original: [UInt8]
    /// In source order, none overlapping.
    let edits: [Edit]
    /// Each preview's `#Preview` through its closing brace, as UTF-8 offsets into the original.
    let previewRanges: [Range<Int>]
    public let text: String

    init(original: [UInt8], edits: [Edit], previewRanges: [Range<Int>] = []) {
        self.original = original
        self.edits = edits
        self.previewRanges = previewRanges
        let ends = [0] + edits.map(\.range.upperBound)
        let starts = edits.map(\.range.lowerBound) + [original.count]
        let kept = zip(ends, starts).map { original[$0..<$1] }
        text = String(decoding: kept[0] + zip(edits, kept.dropFirst()).flatMap { Array($0.text.utf8) + $1 }, as: UTF8.self)
    }

    /// The compiler's diagnostics for `file`, the rewritten one, as if it had compiled the original.
    public func mapDiagnostics(_ diagnostics: [Diagnostic], file: String) -> [Diagnostic] {
        let before = Self.lineStarts(original), after = Self.lineStarts(Array(text.utf8))
        let mapped = diagnostics.map { diagnostic in
            let line = diagnostic.line - 1
            guard diagnostic.file == file, diagnostic.column > 0, before.indices.contains(line), after.indices.contains(line) else { return diagnostic }
            let offset = originalOffset(of: after[line] + diagnostic.column - 1)
            let column = offset - before[line] + 1
            // The compiler gives up on a body that has no type to check it against, and says nothing useful.
            let isUndiagnosable = diagnostic.message.hasPrefix(Self.undiagnosableMessage) && previewRanges.contains { $0.contains(offset) }
            return Diagnostic(file: file, line: diagnostic.line, column: max(1, column), severity: diagnostic.severity,
                              message: isUndiagnosable ? Self.notAViewMessage : diagnostic.message, notes: isUndiagnosable ? [] : diagnostic.notes)
        }
        return Self.namingNonViews(mapped, file: file)
    }

    /// Errors about the call a preview's body is wrapped in mean the body isn't something a preview can show. One each.
    private static func namingNonViews(_ diagnostics: [Diagnostic], file: String) -> [Diagnostic] {
        diagnostics.reduce(into: []) { out, diagnostic in
            guard diagnostic.file == file, diagnostic.message.contains("'\(GuestPreviewMain.makeRoot)'") || diagnostic.message == notAViewMessage else { out.append(diagnostic); return }
            let plain = Diagnostic(file: file, line: diagnostic.line, column: diagnostic.column, severity: diagnostic.severity, message: notAViewMessage)
            if !out.contains(plain) { out.append(plain) }
        }
    }

    /// Where the byte at `offset` of `text` came from; one that was written in came from the start of what it replaced.
    private func originalOffset(of offset: Int) -> Int {
        var growth = 0
        for edit in edits {
            let start = edit.range.lowerBound + growth
            if offset < start { break }
            if offset < start + edit.text.utf8.count { return edit.range.lowerBound }
            growth += edit.text.utf8.count - edit.range.count
        }
        return offset - growth
    }

    private static func lineStarts(_ bytes: [UInt8]) -> [Int] {
        [0] + bytes.indices.filter { bytes[$0] == Ascii.newline }.map { $0 + 1 }
    }
}
