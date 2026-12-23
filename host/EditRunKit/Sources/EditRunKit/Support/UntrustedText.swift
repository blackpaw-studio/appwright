import Foundation

/// The one rule for names and strings that someone else wrote: how long they may be, and how many combining marks may follow
/// each other. Swift normalizes a `String` to hash, compare or search it, which is quadratic in a run of marks, so text that
/// breaks the rule is left out where it enters. What is past that point can be used like any other string.
///
/// Nothing here compares, hashes or normalizes: every check reads the text once, front to back.
enum UntrustedText {
    /// In UTF-16 units. The longest keys in real files are domain names (253) and, in Xcode projects, relative paths.
    static let maxLength = 512
    /// A file's path, in UTF-8 bytes: what the file system takes.
    static let maxPathBytes = 1_024
    /// Unicode's own bound for text that normalizes in a small buffer (UAX #15, Stream-Safe Text Format). Real words stay far
    /// below it in every script.
    static let maxMarks = 30
    /// JSON that describes a project (`project.json`, `Package.resolved`) is a few KB, or a few MB for one of 10,000 files. As
    /// large as a `project.pbxproj` may be.
    static let maxJSONBytes = 8 << 20
    /// How many `#`s may open a raw string. AgentKit's readers of Swift source look for as many at every character of it.
    static let maxRawHashes = 16
    /// How many may follow each other anywhere else: each is looked at from every one before it. Comments have rows of them.
    static let maxHashes = 255
    /// What a report shows of a name that broke the rule, in scalars.
    static let maxReported = 200

    /// No scalar before this one is a combining mark, and no UTF-8 byte before the second is part of one.
    private static let firstMark: Unicode.Scalar = "\u{300}"
    private static let firstMarkByte: UInt8 = 0xCC

    /// The length first: a longer text is never read. The units are copied out as they are, so nothing is bridged.
    static func isUsable(_ text: NSString, maxLength: Int = maxLength) -> Bool {
        let length = text.length
        guard length <= maxLength else { return false }
        let units = [unichar](unsafeUninitializedCapacity: length) { buffer, count in
            if let start = buffer.baseAddress { text.getCharacters(start, range: NSRange(location: 0, length: length)) }
            count = length
        }
        guard units.contains(where: { $0 >= firstMark.value }) else { return true }
        return !hasLongMarkRun(String(decoding: units, as: UTF16.self).unicodeScalars)
    }

    static func isUsable(_ text: String, maxLength: Int = maxLength) -> Bool {
        text.utf16.count <= maxLength && !hasLongMarkRun(text)
    }

    static func isUsablePath(_ path: String) -> Bool {
        path.utf8.count <= maxPathBytes && !hasLongMarkRun(path)
    }

    static func hasLongMarkRun(_ text: String) -> Bool {
        text.utf8.contains { $0 >= firstMarkByte } && hasLongMarkRun(text.unicodeScalars)
    }

    static func hasLongMarkRun(_ scalars: some Sequence<Unicode.Scalar>) -> Bool {
        var marks = 0
        for scalar in scalars {
            marks = isMark(scalar) ? marks + 1 : 0
            if marks > maxMarks { return true }
        }
        return false
    }

    /// Whether Swift source can be handed to AgentKit's readers of it.
    static func isUsableSource(_ source: String) -> Bool {
        var hashes = 0
        for byte in source.utf8 {
            if byte == UInt8(ascii: "\""), hashes > maxRawHashes { return false }
            hashes = byte == UInt8(ascii: "#") ? hashes + 1 : 0
            if hashes > maxHashes { return false }
        }
        return !hasLongMarkRun(source)
    }

    /// Whether JSON can be decoded: a decoder hashes every key, and a run of marks can be spelled `\u0301` too. Read as bytes, not
    /// parsed, so nothing a parser drops (a key given twice) gets past. Only UTF-8 passes.
    static func isUsableJSON(_ json: Data) -> Bool {
        // UTF-8 JSON has no zero byte; UTF-16 and UTF-32 have one beside every bracket.
        guard json.count <= maxJSONBytes, !json.contains(0) else { return false }
        guard json.contains(where: { $0 >= firstMarkByte || $0 == UInt8(ascii: "\\") }) else { return true }
        var units = JSONScalars(String(decoding: json, as: UTF8.self))
        var marks = 0
        while let scalar = units.next() {
            marks = isMark(scalar) ? marks + 1 : 0
            if marks > maxMarks { return false }
        }
        return true
    }

    /// `name` cut so that a report can show it.
    static func forReport(_ name: String) -> String {
        let start = String(String.UnicodeScalarView(name.unicodeScalars.prefix(maxReported)))
        return start.utf8.count == name.utf8.count ? name : start + "…"
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        scalar >= firstMark && scalar.properties.canonicalCombiningClass != .notReordered
    }
}

/// The scalars JSON text stands for, `\uXXXX` read as the one it names. An escape that isn't valid gives some starter: the
/// decoder refuses it.
private struct JSONScalars: IteratorProtocol {
    private var scalars: String.UnicodeScalarView.Iterator

    init(_ text: String) { scalars = text.unicodeScalars.makeIterator() }

    mutating func next() -> Unicode.Scalar? {
        guard let scalar = scalars.next() else { return nil }
        guard scalar == "\\" else { return scalar }
        // `\\` and `\"` are read whole, so what follows them isn't taken for an escape.
        guard scalars.next() == "u" else { return " " }
        let unit = hexUnit()
        guard UTF16.isLeadSurrogate(unit) else { return Unicode.Scalar(unit) ?? " " }
        // The other half is an escape of its own.
        guard scalars.next() == "\\", scalars.next() == "u" else { return " " }
        let trail = hexUnit()
        guard UTF16.isTrailSurrogate(trail) else { return " " }
        return UTF16.decode(UTF16.EncodedScalar([unit, trail]))
    }

    private mutating func hexUnit() -> UInt16 {
        (0..<4).reduce(0) { value, _ in value << 4 | UInt16(scalars.next().flatMap { Int(String($0), radix: 16) } ?? 0) }
    }
}
