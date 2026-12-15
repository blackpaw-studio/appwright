import Foundation

/// One `#Preview` block of a source file. Ranges are UTF-8 offsets into the scanned source.
public struct PreviewBlock: Equatable, Sendable {
    /// Source order in the file, from 0.
    public let index: Int
    /// The preview's name when it's a constant string; nil for an unnamed or computed one.
    public let name: String?
    /// 1-based line of `#Preview`.
    public let line: Int
    /// `#Preview` through its closing brace.
    public let macroRange: Range<Int>
    /// What is between the braces.
    public let bodyRange: Range<Int>
}

/// Finds a file's `#Preview` blocks by reading the source, so nothing depends on what the macro expands to.
public enum PreviewScanner {
    static let macroName = "#Preview"

    /// Blocks in source order. One whose brackets aren't closed is left out, and so is a widget preview (`as:`), which
    /// renders a timeline instead of a view.
    public static func scan(_ source: String) -> [PreviewBlock] {
        let lexer = SwiftLexer(source)
        let lexemes = lexer.lexemes()
        var blocks: [PreviewBlock] = []
        var line = 1
        var i = 0
        while i < lexemes.count {
            let lexeme = lexemes[i]
            if lexeme.kind == .word, lexer.text(lexeme.range) == macroName,
               let found = match(at: i, lexemes: lexemes, lexer: lexer) {
                if !found.isWidget {
                    blocks.append(PreviewBlock(index: blocks.count, name: found.name, line: line,
                                               macroRange: lexeme.range.lowerBound..<lexemes[found.close].range.upperBound,
                                               bodyRange: lexemes[found.open].range.upperBound..<lexemes[found.close].range.lowerBound))
                }
                line += lexemes[i...found.close].reduce(0) { $0 + lexer.newlines(in: $1) }
                i = found.close + 1
            } else {
                line += lexer.newlines(in: lexeme)
                i += 1
            }
        }
        return blocks
    }

    /// Lexeme indices of the body's braces, and what the arguments say.
    private struct Match {
        let name: String?
        let isWidget: Bool
        let open: Int
        let close: Int
    }

    private static func match(at start: Int, lexemes: [SwiftLexeme], lexer: SwiftLexer) -> Match? {
        guard var next = lexemes.significant(from: start + 1) else { return nil }
        var arguments: ArraySlice<SwiftLexeme> = []
        if lexemes[next].kind == .punctuation(Ascii.openParen) {
            guard let close = lexemes.closing(of: next, open: Ascii.openParen, close: Ascii.closeParen),
                  let after = lexemes.significant(from: close + 1) else { return nil }
            arguments = lexemes[(next + 1)..<close]
            next = after
        }
        guard lexemes[next].kind == .punctuation(Ascii.openBrace),
              let close = lexemes.closing(of: next, open: Ascii.openBrace, close: Ascii.closeBrace) else { return nil }
        let significant = arguments.filter { !$0.isTrivia }
        return Match(name: name(in: significant, lexer: lexer), isWidget: hasLabel("as", in: significant, lexer: lexer),
                     open: next, close: close)
    }

    /// The first argument when it is an unlabelled constant string on its own.
    private static func name(in arguments: [SwiftLexeme], lexer: SwiftLexer) -> String? {
        guard let first = arguments.first, first.kind == .string,
              arguments.count == 1 || arguments[1].kind == .punctuation(Ascii.comma) else { return nil }
        return SwiftStringLiteral.constantValue(lexer.text(first.range))
    }

    /// Whether `label:` appears among the arguments themselves, not inside a nested call.
    private static func hasLabel(_ label: String, in arguments: [SwiftLexeme], lexer: SwiftLexer) -> Bool {
        var depth = 0
        for (i, lexeme) in arguments.enumerated() {
            depth += lexeme.bracketDelta
            if depth == 0, lexeme.kind == .word, lexer.text(lexeme.range) == label, i + 1 < arguments.count,
               arguments[i + 1].kind == .punctuation(Ascii.colon) { return true }
        }
        return false
    }
}

extension SwiftLexer {
    /// Line breaks a lexeme spans: a string or comment may hold several.
    func newlines(in lexeme: SwiftLexeme) -> Int {
        switch lexeme.kind {
        case .newline: 1
        case .string, .comment, .regex: newlines(in: lexeme.range)
        default: 0
        }
    }

    /// `\n`, `\r\n` and a lone `\r` each end one line, as the compiler counts them.
    func newlines(in range: Range<Int>) -> Int {
        range.reduce(0) { count, i in
            let isBreak = bytes[i] == Ascii.newline
                || (bytes[i] == Ascii.carriageReturn && !(i + 1 < range.upperBound && bytes[i + 1] == Ascii.newline))
            return count + (isBreak ? 1 : 0)
        }
    }
}

extension SwiftLexeme {
    /// +1 for an opening bracket of any kind, -1 for a closing one.
    var bracketDelta: Int {
        guard case .punctuation(let byte) = kind else { return 0 }
        switch byte {
        case Ascii.openParen, Ascii.openBrace, UInt8(ascii: "["): return 1
        case Ascii.closeParen, Ascii.closeBrace, UInt8(ascii: "]"): return -1
        default: return 0
        }
    }
}

extension Array where Element == SwiftLexeme {
    /// The first lexeme from `index` on that isn't whitespace or a comment.
    func significant(from index: Int) -> Int? { self[Swift.min(index, count)...].firstIndex { !$0.isTrivia } }

    /// The bracket that closes the one at `index`. Only this kind of bracket counts, so a stray one of another kind in
    /// half-typed code doesn't throw it off.
    func closing(of index: Int, open: UInt8, close: UInt8) -> Int? {
        var depth = 0
        for i in index..<count {
            if self[i].kind == .punctuation(open) { depth += 1 }
            if self[i].kind == .punctuation(close) { depth -= 1; if depth == 0 { return i } }
        }
        return nil
    }
}
