import Foundation

/// Turns a file's `#Preview` blocks into code the generated main can call (`GuestPreviewMain`). Only ever applied to a
/// build's snapshot copy, never to the user's file.
///
/// Each block becomes one declaration, an enum, so attributes in front of `#Preview` (`@available`) keep covering all of
/// it, and it stays in its file, where `private` views are visible. Every line keeps its number and the body keeps its
/// columns, so diagnostics still point at the user's code.
public enum PreviewRewriter {
    static let previewableAttribute = "@Previewable"

    /// Nested beside the user's own code, so it mustn't shadow a type of theirs.
    private static let contentType = "__AppwrightContent"

    static func typeName(index: Int) -> String { "__AppwrightPreview_\(index)" }

    /// `blocks` come from scanning this same `source`; ones that don't fit it are ignored.
    public static func rewrite(_ source: String, blocks: [PreviewBlock]) -> String {
        let lexer = SwiftLexer(source)
        let fitting = blocks.filter { $0.macroRange.upperBound <= lexer.bytes.count }
        guard !fitting.isEmpty else { return source }
        let lexemes = lexer.lexemes()
        return apply(fitting.flatMap { edits(for: $0, lexemes: lexemes, lexer: lexer) }, to: lexer)
    }

    private struct Edit {
        let range: Range<Int>
        let text: String
    }

    private static func apply(_ edits: [Edit], to lexer: SwiftLexer) -> String {
        var out: [UInt8] = []
        var position = 0
        for edit in edits {
            out += lexer.bytes[position..<edit.range.lowerBound]
            out += edit.text.utf8
            position = edit.range.upperBound
        }
        out += lexer.bytes[position...]
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: One block

    private static func edits(for block: PreviewBlock, lexemes: [SwiftLexeme], lexer: SwiftLexer) -> [Edit] {
        let opening = block.macroRange.lowerBound..<block.bodyRange.lowerBound
        let closing = block.bodyRange.upperBound..<block.macroRange.upperBound
        let root = "enum \(typeName(index: block.index)) { @MainActor static func root() -> \(GuestPreviewMain.rootType) { \(GuestPreviewMain.makeRoot) {"
        // Arguments may have spanned lines; keep their line breaks (and only those).
        let breaks = String(decoding: lexer.bytes[opening].filter { $0 == Ascii.newline || $0 == Ascii.carriageReturn }, as: UTF8.self)

        let body = lexemes.filter { block.bodyRange.contains($0.range.lowerBound) }
        let attributes = previewables(in: body, lexer: lexer)
        guard let last = attributes.last else {
            return [Edit(range: opening, text: root + breaks), Edit(range: closing, text: "} } }")]
        }
        // `@Previewable` state only updates as a property of an installed view, so the declarations become members of one.
        // Anything written before the last of them becomes a member too.
        let bodyStart = endOfDeclaration(from: last, in: body, lexer: lexer)
        return [Edit(range: opening, text: root + " \(contentType)() } } ; struct \(contentType): SwiftUI.View {" + breaks)]
            + attributes.map { Edit(range: body[$0].range, text: String(repeating: " ", count: body[$0].range.count)) }
            + [Edit(range: bodyStart.offset..<bodyStart.offset,
                    text: (bodyStart.isSeparated ? "" : " ;") + " var body: some SwiftUI.View {"),
               Edit(range: closing, text: "} } }")]
    }

    /// Indices of the `@Previewable`s that start a statement of the body itself.
    private static func previewables(in body: [SwiftLexeme], lexer: SwiftLexer) -> [Int] {
        var depth = 0
        return body.indices.filter { i in
            depth += body[i].bracketDelta
            return depth == 0 && body[i].kind == .word && lexer.text(body[i].range) == previewableAttribute
        }
    }

    // MARK: Where a declaration ends

    /// Just past the declaration that starts at `start`, or past the `;` that follows it (`isSeparated`).
    private static func endOfDeclaration(from start: Int, in body: [SwiftLexeme],
                                         lexer: SwiftLexer) -> (offset: Int, isSeparated: Bool) {
        var depth = 0
        var hasKeyword = false
        var last = start
        for i in body.indices[start...].dropFirst() {
            let lexeme = body[i]
            if depth == 0, lexeme.kind == .punctuation(Ascii.semicolon) { return (lexeme.range.upperBound, true) }
            if depth == 0, hasKeyword, lexeme.kind == .newline,
               !continues(after: last, next: body.significant(from: i), in: body, lexer: lexer) { break }
            if lexeme.isTrivia { continue }
            if depth == 0, lexeme.kind == .word, ["var", "let"].contains(lexer.text(lexeme.range)) { hasKeyword = true }
            depth += lexeme.bracketDelta
            last = i
        }
        return (body[last].range.upperBound, false)
    }

    /// Whether an expression goes on past a line break: the line ends in an operator, or the next one starts with one.
    private static func continues(after last: Int, next: Int?, in body: [SwiftLexeme], lexer: SwiftLexer) -> Bool {
        guard let next else { return false }
        if case .punctuation(let byte) = body[last].kind {
            if [UInt8(ascii: "="), Ascii.comma, Ascii.colon].contains(byte) { return true }
            // `1 +` goes on; `Int?` and `x!` don't. A run of operator characters counts from its start.
            if isOperator(byte), isSpaceBeforeOperator(endingAt: last, in: body) { return true }
        }
        switch body[next].kind {
        case .punctuation(UInt8(ascii: ".")), .punctuation(Ascii.comma), .punctuation(Ascii.colon): return true
        case .punctuation(let byte) where isOperator(byte):
            let end = body[next...].firstIndex { if case .punctuation(let b) = $0.kind { !isOperator(b) } else { true } }
            return end.map { body[$0].isTrivia } ?? false   // `- 1` is binary, `-1` starts a new statement
        case .word: return ["else", "as", "is"].contains(lexer.text(body[next].range))
        default: return false
        }
    }

    private static func isOperator(_ byte: UInt8) -> Bool { "+-*/%&|^~<>=!?".utf8.contains(byte) }

    private static func isSpaceBeforeOperator(endingAt last: Int, in body: [SwiftLexeme]) -> Bool {
        let before = body[..<last].lastIndex { if case .punctuation(let b) = $0.kind { !isOperator(b) } else { true } }
        return before.map { body[$0].isTrivia } ?? false
    }
}
