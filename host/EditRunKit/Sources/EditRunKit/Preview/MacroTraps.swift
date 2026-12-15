/// Code that makes one of Apple's macro plugins trap instead of reporting an error. Plugins run inside this process,
/// so the trap would take the app down; it has to be caught before the compiler sees the code.
///
/// Known: SwiftUI's `@State` on a variable with neither a type nor a value (`@State var name`, as it's being typed).
/// That never compiles anyway, so this reports the compiler's own error for it.
public enum MacroTraps {
    static let message = "type annotation missing in pattern"
    private static let otherDeclarations: Set = ["let", "func", "struct", "class", "enum", "init", "extension", "actor", "protocol"]
    /// What the next line may start with when the name itself isn't typed yet.
    private static let notNames: Set = otherDeclarations.union(["_", "var", "private", "fileprivate", "internal", "public", "static", "some"])

    public static func scan(_ source: String, file: String) -> [Diagnostic] {
        let lexer = SwiftLexer(source)
        let tokens = lexer.lexemes().filter { !$0.isTrivia }
        return tokens.indices.compactMap { i in
            untypedName(afterStateAt: i, in: tokens, lexer: lexer).map { diagnostic(at: $0.range.lowerBound, in: lexer.bytes, file: file) }
        }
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

    private static func diagnostic(at offset: Int, in bytes: [UInt8], file: String) -> Diagnostic {
        let lineStart = bytes[..<offset].lastIndex(of: Ascii.newline).map { $0 + 1 } ?? 0
        let line = bytes[..<offset].reduce(1) { $1 == Ascii.newline ? $0 + 1 : $0 }
        return Diagnostic(file: file, line: line, column: offset - lineStart + 1, severity: .error, message: message)
    }
}
