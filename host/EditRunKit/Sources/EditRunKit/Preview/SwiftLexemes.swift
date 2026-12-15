import Foundation

/// A coarse split of Swift source: enough to match brackets without being fooled by strings, comments or regexes.
/// Never fails. Half-typed code gives lexemes that end at the line (or file) end.
struct SwiftLexeme: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case whitespace
        case newline
        case comment
        /// A whole literal, interpolations included.
        case string
        case regex
        /// An identifier, keyword or number; also `#word` and `@word`, with the sign.
        case word
        /// One byte of anything else.
        case punctuation(UInt8)
    }

    let kind: Kind
    /// UTF-8 offsets.
    let range: Range<Int>

    var isTrivia: Bool { kind == .whitespace || kind == .newline || kind == .comment }
}

struct SwiftLexer {
    /// How deep strings inside interpolations inside strings are followed. Far past real code; unclosed literals in a
    /// half-typed file nest in each other and would otherwise overflow the stack.
    static let maxNesting = 16

    let bytes: [UInt8]

    init(_ source: String) { bytes = Array(source.utf8) }

    func lexemes() -> [SwiftLexeme] {
        var out: [SwiftLexeme] = []
        var position = 0
        var previous: SwiftLexeme?
        while position < bytes.count {
            let lexeme = next(at: position, limit: bytes.count, after: previous, nesting: 0)
            out.append(lexeme)
            if !lexeme.isTrivia { previous = lexeme }
            position = lexeme.range.upperBound
        }
        return out
    }

    func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    // MARK: One lexeme

    private func next(at start: Int, limit: Int, after previous: SwiftLexeme?, nesting: Int) -> SwiftLexeme {
        func lexeme(_ kind: SwiftLexeme.Kind, to end: Int) -> SwiftLexeme { SwiftLexeme(kind: kind, range: start..<min(end, limit)) }
        let byte = bytes[start]
        if byte == Ascii.newline { return lexeme(.newline, to: start + 1) }
        if byte == Ascii.carriageReturn { return lexeme(.newline, to: start + (at(start + 1, limit) == Ascii.newline ? 2 : 1)) }
        if byte == Ascii.space || byte == Ascii.tab {
            return lexeme(.whitespace, to: end(from: start, limit: limit) { $0 == Ascii.space || $0 == Ascii.tab })
        }
        if has("//", at: start, limit) { return lexeme(.comment, to: lineEnd(from: start, limit: limit)) }
        if has("/*", at: start, limit) { return lexeme(.comment, to: blockCommentEnd(from: start, limit: limit)) }
        if let end = stringEnd(from: start, limit: limit, nesting: nesting) { return lexeme(.string, to: end) }
        if let end = regexEnd(from: start, limit: limit, after: previous) { return lexeme(.regex, to: end) }
        if byte == Ascii.backtick, let close = bytes[(start + 1)..<lineEnd(from: start, limit: limit)].firstIndex(of: Ascii.backtick) {
            return lexeme(.word, to: close + 1)
        }
        let isSigil = byte == Ascii.hash || byte == Ascii.atSign
        let wordStart = isSigil ? start + 1 : start
        let wordEnd = end(from: wordStart, limit: limit, while: Self.isWord)
        return wordEnd > wordStart ? lexeme(.word, to: wordEnd) : lexeme(.punctuation(byte), to: start + 1)
    }

    /// Letters, digits, `_`, `$` and every non-ASCII byte (identifiers may hold any of them).
    private static func isWord(_ byte: UInt8) -> Bool {
        byte >= 0x80 || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "$") || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
            || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
    }

    // MARK: Multi-byte lexemes

    private func blockCommentEnd(from start: Int, limit: Int) -> Int {
        var depth = 0
        var i = start
        while i < limit {
            if has("/*", at: i, limit) { depth += 1; i += 2 }
            else if has("*/", at: i, limit) { depth -= 1; i += 2; if depth == 0 { return i } }
            else { i += 1 }
        }
        return limit
    }

    /// The end of the string literal (plain, raw or multi-line) that starts at `start`; nil when none does.
    /// An unterminated one ends with its line, or at `limit` for a multi-line literal.
    private func stringEnd(from start: Int, limit: Int, nesting: Int) -> Int? {
        let open = end(from: start, limit: limit) { $0 == Ascii.hash }
        let hashes = open - start
        guard at(open, limit) == Ascii.quote else { return nil }
        let pounds = String(repeating: "#", count: hashes)
        let isMultiline = has("\"\"\"", at: open, limit)
        let closing = (isMultiline ? "\"\"\"" : "\"") + pounds
        let escape = "\\" + pounds
        // An interpolation may not outlive the literal's own reach, which keeps unclosed ones linear to skip.
        let reach = isMultiline ? limit : lineEnd(from: start, limit: limit)
        var i = open + (isMultiline ? 3 : 1)
        while i < reach {
            if has(closing, at: i, reach) { return i + closing.utf8.count }
            guard has(escape, at: i, reach) else { i += 1; continue }
            i += escape.utf8.count
            if at(i, reach) == Ascii.openParen {
                guard let close = interpolationEnd(from: i, limit: reach, nesting: nesting + 1) else { return reach }
                i = close
            } else {
                i += 1
            }
        }
        return reach
    }

    /// Past the `)` that closes the `(` at `start`; nil when it isn't closed before `limit`, or nests too deep.
    private func interpolationEnd(from start: Int, limit: Int, nesting: Int) -> Int? {
        guard nesting <= Self.maxNesting else { return nil }
        var depth = 0
        var position = start
        var previous: SwiftLexeme?
        while position < limit {
            let lexeme = next(at: position, limit: limit, after: previous, nesting: nesting)
            position = lexeme.range.upperBound
            if !lexeme.isTrivia { previous = lexeme }
            if lexeme.kind == .punctuation(Ascii.openParen) { depth += 1 }
            if lexeme.kind == .punctuation(Ascii.closeParen) { depth -= 1; if depth == 0 { return position } }
        }
        return nil
    }

    /// `/…/` where an operand may start and the text doesn't begin with a space, or `#/…/#`. Nil for a division.
    private func regexEnd(from start: Int, limit: Int, after previous: SwiftLexeme?) -> Int? {
        let open = end(from: start, limit: limit) { $0 == Ascii.hash }
        let hashes = open - start
        guard at(open, limit) == Ascii.slash else { return nil }
        if hashes == 0 {
            guard canStartOperand(after: previous), let first = at(open + 1, limit),
                  ![Ascii.space, Ascii.tab, Ascii.newline, Ascii.carriageReturn].contains(first) else { return nil }
        }
        let closing = "/" + String(repeating: "#", count: hashes)
        // Only the `#/` form may span lines.
        let reach = hashes == 0 ? lineEnd(from: start, limit: limit) : limit
        var i = open + 1
        while i < reach {
            if bytes[i] == Ascii.backslash { i += 2; continue }
            if has(closing, at: i, reach) { return i + closing.utf8.count }
            i += 1
        }
        return nil
    }

    private func canStartOperand(after previous: SwiftLexeme?) -> Bool {
        guard let previous else { return true }
        switch previous.kind {
        case .punctuation(let byte): return ![Ascii.closeParen, UInt8(ascii: "]"), Ascii.closeBrace, UInt8(ascii: "!"), UInt8(ascii: "?")].contains(byte)
        case .word: return ["return", "in", "case", "try", "await", "else", "where"].contains(text(previous.range))
        default: return false
        }
    }

    // MARK: Bytes

    private func at(_ index: Int, _ limit: Int) -> UInt8? { index < limit ? bytes[index] : nil }

    private func has(_ text: String, at index: Int, _ limit: Int) -> Bool {
        let utf8 = text.utf8
        return index + utf8.count <= limit && bytes[index..<(index + utf8.count)].elementsEqual(utf8)
    }

    private func end(from start: Int, limit: Int, while matches: (UInt8) -> Bool) -> Int {
        guard start < limit else { return limit }
        return bytes[start..<limit].firstIndex { !matches($0) } ?? limit
    }

    private func lineEnd(from start: Int, limit: Int) -> Int {
        end(from: start, limit: limit) { $0 != Ascii.newline && $0 != Ascii.carriageReturn }
    }
}

enum Ascii {
    static let newline = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r"), space = UInt8(ascii: " "), tab = UInt8(ascii: "\t")
    static let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\"), backtick = UInt8(ascii: "`"), slash = UInt8(ascii: "/")
    static let hash = UInt8(ascii: "#"), atSign = UInt8(ascii: "@")
    static let openParen = UInt8(ascii: "("), closeParen = UInt8(ascii: ")")
    static let openBrace = UInt8(ascii: "{"), closeBrace = UInt8(ascii: "}")
    static let colon = UInt8(ascii: ":"), comma = UInt8(ascii: ","), semicolon = UInt8(ascii: ";")
}
