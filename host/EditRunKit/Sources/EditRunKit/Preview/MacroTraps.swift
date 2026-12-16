/// Half-typed code that crashes the compiler or a macro plugin instead of getting an error. Both run inside this
/// process, so the app would go down with them; it has to be caught before the compiler sees the code.
///
/// Known, from `scripts/spike/preview-crash-sweep.sh`. Neither compiles in normal code, so this reports the compiler's own error. Accepted false positives: the scan ignores
/// `#if`, so a trapped form inside an inactive branch is still refused, as is a project-defined non-generic `State` wrapper.
/// - SwiftUI's `@State` on a variable with neither a type nor a value (`@State var name`) traps in Apple's plugin.
/// - A `#Preview` whose brackets aren't closed can't be rewritten, and the compiler dereferences null resolving the macro.
public enum MacroTraps {
    static let untypedMessage = "type annotation missing in pattern"
    static let unclosedMessage = "expected '}' at end of closure"
    private static let otherDeclarations: Set = ["let", "func", "struct", "class", "enum", "init", "extension", "actor", "protocol"]
    /// What the next line may start with when the name itself isn't typed yet.
    private static let notNames: Set = otherDeclarations.union(["_", "var", "private", "fileprivate", "internal", "public", "static", "some"])

    public static func scan(_ source: String, file: String) -> [Diagnostic] {
        let lexer = SwiftLexer(source)
        let tokens = lexer.lexemes().filter { !$0.isTrivia }
        return tokens.indices.compactMap { i in
            if let name = untypedName(afterStateAt: i, in: tokens, lexer: lexer) {
                return diagnostic(untypedMessage, at: name.range.lowerBound, in: lexer.bytes, file: file)
            }
            return isUnclosedPreview(at: i, in: tokens, lexer: lexer)
                ? diagnostic(unclosedMessage, at: tokens[i].range.lowerBound, in: lexer.bytes, file: file) : nil
        }
    }

    /// Whether a `#Preview` in `source` has brackets that aren't closed. `scan` then reports it, so no build of the file succeeds.
    static func hasUnclosedPreview(_ source: String) -> Bool {
        let lexer = SwiftLexer(source)
        let tokens = lexer.lexemes().filter { !$0.isTrivia }
        return tokens.indices.contains { isUnclosedPreview(at: $0, in: tokens, lexer: lexer) }
    }

    private static func isUnclosedPreview(at i: Int, in tokens: [SwiftLexeme], lexer: SwiftLexer) -> Bool {
        lexer.text(tokens[i].range) == PreviewScanner.macroName && isUnclosed(after: i, in: tokens)
    }

    /// Whether the macro's arguments or trailing closure open a bracket that isn't closed, or is closed by another kind.
    private static func isUnclosed(after macro: Int, in tokens: [SwiftLexeme]) -> Bool {
        var i = macro + 1
        if tokens.indices.contains(i), tokens[i].kind == .punctuation(Ascii.openParen) {
            guard let close = closing(of: i, in: tokens) else { return true }
            i = close + 1
        }
        guard tokens.indices.contains(i), tokens[i].kind == .punctuation(Ascii.openBrace) else { return false }
        return closing(of: i, in: tokens) == nil
    }

    private static func closing(of open: Int, in tokens: [SwiftLexeme]) -> Int? {
        let pairs = [Ascii.openParen: Ascii.closeParen, Ascii.openBrace: Ascii.closeBrace, UInt8(ascii: "["): UInt8(ascii: "]")]
        var expected: [UInt8] = []
        for i in open..<tokens.count {
            guard case .punctuation(let byte) = tokens[i].kind else { continue }
            if let close = pairs[byte] { expected.append(close); continue }
            guard pairs.values.contains(byte) else { continue }
            guard expected.popLast() == byte else { return nil }
            if expected.isEmpty { return i }
        }
        return nil
    }

    /// The name declared by the `@State` at `start`, when it has no type and no value.
    private static func untypedName(afterStateAt start: Int, in tokens: [SwiftLexeme], lexer: SwiftLexer) -> SwiftLexeme? {
        func text(_ i: Int) -> String? { tokens.indices.contains(i) ? lexer.text(tokens[i].range) : nil }
        var i = start
        if text(i) == "@SwiftUI", text(i + 1) == ".", text(i + 2) == "State" { i += 3 }
        else if text(i) == "@State" { i += 1 }
        else { return nil }
        // `@State(initialValue: 1) var a` takes its type from the argument; only empty parentheses trap.
        if text(i) == "(" {
            guard text(i + 1) == ")" else { return nil }
            i += 2
        }
        // Other attributes and modifiers, with their arguments: `@MainActor`, `private(set)`.
        while let word = text(i), word != "var" {
            if word == "(" { i = closing(from: i, text: text) } else if word != ".", tokens[i].kind != .word { return nil }
            i += 1
            if otherDeclarations.contains(word) { return nil }
        }
        guard text(i) == "var", let name = text(i + 1), tokens[i + 1].kind == .word,
              !notNames.contains(name), !name.hasPrefix("@"), !name.hasPrefix("#") else { return nil }
        return [":", "=", ","].contains(text(i + 2)) ? nil : tokens[i + 1]
    }

    private static func closing(from open: Int, text: (Int) -> String?) -> Int {
        var depth = 0
        var i = open
        while let token = text(i) {
            if token == "(" { depth += 1 }
            if token == ")" { depth -= 1; if depth == 0 { return i } }
            i += 1
        }
        return i
    }

    private static func diagnostic(_ message: String, at offset: Int, in bytes: [UInt8], file: String) -> Diagnostic {
        let lineStart = bytes[..<offset].lastIndex(of: Ascii.newline).map { $0 + 1 } ?? 0
        let line = bytes[..<offset].reduce(1) { $1 == Ascii.newline ? $0 + 1 : $0 }
        return Diagnostic(file: file, line: line, column: offset - lineStart + 1, severity: .error, message: message)
    }
}
