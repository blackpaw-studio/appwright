import Foundation

/// Where each key of the top-level dictionary is. `PropertyListSerialization` doesn't say, and a nested dictionary or a
/// comment can hold the same `<key>`.
///
/// The file can come from a stranger and is scanned on every build, so this reads forward only: whatever a construct holds
/// is skipped once, and one that never ends finishes the scan.
struct InfoPlistKeyLines {
    /// For a file that has already parsed. A key given twice has its last line, the one whose value counts. A key spelled
    /// with character escapes or CDATA, or a very long one, isn't found.
    private(set) var lines: [String: Int] = [:]
    /// Byte reads, repeated ones included: what a test compares with the file's size.
    private(set) var reads = 0

    /// A longer key can't be one `UntrustedPlist` let through (a UTF-16 unit is at most 3 bytes), and is slow to hash.
    private static let maxKeyBytes = 3 * UntrustedPlist.maxKeyLength

    private let bytes: [UInt8]
    private var index = 0
    private var line = 1
    private var depth = 0
    /// The `<key>` just passed, until its text ends.
    private var openKey: (textStart: Int, line: Int)?

    static func scan(_ data: Data) -> InfoPlistKeyLines {
        var scanner = InfoPlistKeyLines(bytes: [UInt8](data))
        while scanner.skipToTagStart(), scanner.readConstruct() {}
        return scanner
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    // MARK: Constructs

    /// Reads one `<…>` from its first byte. False when it never ends, or when the root value is complete: the parser ignores
    /// what follows that, so it can be anything.
    private mutating func readConstruct() -> Bool {
        if starts(with: "<!--") { openKey = nil; return skip("<!--", past: "-->") }
        if starts(with: "<![CDATA[") { openKey = nil; return skip("<![CDATA[", past: "]]>") }
        if starts(with: "<?") { openKey = nil; return skip("<?", past: "?>") }
        if starts(with: "<!") { openKey = nil; return skipDoctype() }
        return readTag()
    }

    private mutating func readTag() -> Bool {
        let start = index, startLine = line
        advance()
        let isClosing = byte() == UInt8(ascii: "/")
        if isClosing { advance() }
        let nameStart = index
        while let next = byte(), !Self.endsName(next) { advance() }
        let name = bytes[nameStart..<index]
        while let next = byte(), next != UInt8(ascii: ">") { advance() }
        guard byte() != nil else { return false }
        let isEmpty = !isClosing && bytes[index - 1] == UInt8(ascii: "/")
        advance()

        let key = openKey
        openKey = nil
        if name.elementsEqual("key".utf8) {
            guard depth == 1 else { return true }
            if !isClosing, !isEmpty { openKey = (index, startLine) }
            if isClosing, let key, start - key.textStart <= Self.maxKeyBytes {
                lines[String(decoding: bytes[key.textStart..<start], as: UTF8.self)] = key.line
            }
        } else if name.elementsEqual("dict".utf8) || name.elementsEqual("array".utf8) {
            if !isEmpty { depth += isClosing ? -1 : 1 }
            return depth > 0
        }
        return true
    }

    /// `<!DOCTYPE … >`, with or without declarations in brackets.
    private mutating func skipDoctype() -> Bool {
        while let next = byte(), next != UInt8(ascii: ">"), next != UInt8(ascii: "[") { advance() }
        if byte() == UInt8(ascii: "[") {
            guard skipDeclarations() else { return false }
        }
        return skip("", past: ">")
    }

    /// The bracketed part. A bracket inside a quoted value, a comment or a processing instruction doesn't end it.
    private mutating func skipDeclarations() -> Bool {
        advance()
        while let next = byte() {
            switch next {
            case UInt8(ascii: "]"):
                advance()
                return true
            case UInt8(ascii: "\""), UInt8(ascii: "'"):
                advance()
                while let inner = byte(), inner != next { advance() }
                guard byte() != nil else { return false }
                advance()
            case UInt8(ascii: "<") where starts(with: "<!--"):
                guard skip("<!--", past: "-->") else { return false }
            case UInt8(ascii: "<") where starts(with: "<?"):
                guard skip("<?", past: "?>") else { return false }
            default:
                advance()
            }
        }
        return false
    }

    // MARK: Bytes

    private mutating func skipToTagStart() -> Bool {
        while let next = byte() {
            if next == UInt8(ascii: "<") { return true }
            advance()
        }
        return false
    }

    /// Skips from `opening`, which is next, to after `terminator`. The two can't overlap: `<!-->` is still open. False, at the
    /// end of the file, when the terminator never comes.
    private mutating func skip(_ opening: StaticString, past terminator: StaticString) -> Bool {
        for _ in 0..<opening.utf8CodeUnitCount { advance() }
        while byte() != nil {
            if starts(with: terminator) {
                for _ in 0..<terminator.utf8CodeUnitCount { advance() }
                return true
            }
            advance()
        }
        return false
    }

    private mutating func starts(with text: StaticString) -> Bool {
        for offset in 0..<text.utf8CodeUnitCount where byte(ahead: offset) != text.utf8Start[offset] { return false }
        return true
    }

    private mutating func byte(ahead offset: Int = 0) -> UInt8? {
        reads += 1
        return index + offset < bytes.count ? bytes[index + offset] : nil
    }

    /// The only way forward. Lines are counted like the parser's: CR, LF and CRLF each end one.
    private mutating func advance() {
        let cr = UInt8(ascii: "\r"), lf = UInt8(ascii: "\n")
        if bytes[index] == cr || (bytes[index] == lf && (index == 0 || bytes[index - 1] != cr)) { line += 1 }
        index += 1
    }

    private static func endsName(_ byte: UInt8) -> Bool {
        [UInt8(ascii: ">"), UInt8(ascii: "/"), UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\r"), UInt8(ascii: "\n")].contains(byte)
    }
}
