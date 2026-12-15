import Foundation

enum SwiftStringLiteral {
    /// The value of a one-line string literal; nil when it's interpolated, multi-line, unterminated or uses an escape
    /// that isn't valid.
    static func constantValue(_ literal: String) -> String? {
        let hashes = literal.prefix { $0 == "#" }.count
        let pounds = String(repeating: "#", count: hashes)
        let quoted = literal.dropFirst(hashes)
        guard quoted.count >= 2 + hashes, quoted.first == "\"", quoted.hasSuffix("\"" + pounds), !quoted.hasPrefix("\"\"\"") else { return nil }
        var rest = quoted.dropFirst().dropLast(1 + hashes)
        let escape = "\\" + pounds
        var value = ""
        while let character = rest.first {
            guard rest.hasPrefix(escape) else { value.append(character); rest = rest.dropFirst(); continue }
            rest = rest.dropFirst(escape.count)
            guard let code = rest.first else { return nil }
            rest = rest.dropFirst()
            switch code {
            case "n": value.append("\n")
            case "t": value.append("\t")
            case "r": value.append("\r")
            case "0": value.append("\0")
            case "\"", "'", "\\": value.append(code)
            case "u":
                guard rest.first == "{", let close = rest.firstIndex(of: "}"),
                      let scalar = UInt32(rest[rest.index(after: rest.startIndex)..<close], radix: 16).flatMap(Unicode.Scalar.init)
                else { return nil }
                value.unicodeScalars.append(scalar)
                rest = rest[rest.index(after: close)...]
            default: return nil   // `\(`: the name isn't known until it runs
            }
        }
        return value
    }
}
