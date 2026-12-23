import Foundation
import AgentKit

/// Turns arbitrary file names into names a project accepts, and keeps them unique ignoring case.
enum ImportNames {
    static let swiftSuffix = ".swift"

    /// A name `ProjectStore.validateFileName` accepts, as close to `raw` (a `.swift` file name) as possible.
    static func sourceName(_ raw: String) -> String {
        var stem = String(raw.dropLast(raw.hasSuffix(swiftSuffix) ? swiftSuffix.count : 0))
        stem = String(stem.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || $0 == "/" ? "_" : Character($0) })
        while stem.contains("..") { stem = stem.replacingOccurrences(of: "..", with: "_") }
        stem = String(stem.drop { $0 == "." })
        let name = (stem.isEmpty ? "File" : stem) + swiftSuffix
        return (try? ProjectStore.validateFileName(name, existing: [])) != nil ? name : "File" + swiftSuffix
    }

    /// A plain asset name (`AssetName.isPlainName`) keeping `raw`'s extension; nil when the extension isn't an asset
    /// type (which also bounds its length).
    static func assetName(_ raw: String) -> String? {
        let ext = AssetName.fileExtension(of: raw)
        guard AssetKind(fileName: raw) != nil, ext.count + 2 <= AssetName.maxLength else { return nil }
        var stem = String(raw.dropLast(ext.count + 1))
        stem = String(stem.unicodeScalars.map { isPlain($0) ? Character($0) : "_" })
        if let first = stem.unicodeScalars.first, !(isAlnum(first) || first == "_") { stem = "_" + stem }
        if stem.isEmpty { stem = "asset" }
        let suffix = "." + ext
        return String(stem.prefix(max(1, AssetName.maxLength - suffix.count))) + suffix
    }

    /// A folder name made safe to use as a prefix: letters, digits and underscores.
    static func prefix(_ folder: String) -> String {
        String(folder.unicodeScalars.map { isAlnum($0) || $0 == "_" ? Character($0) : "_" })
    }

    /// The key two names collide on: Unicode case folding over the composed form, as APFS compares names
    /// (`σ.swift` and `ς.swift` are one file there). Every import collision check uses it.
    static func collisionKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping
    }

    static func lastComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private static func isAlnum(_ s: Unicode.Scalar) -> Bool {
        (0x30...0x39).contains(s.value) || (0x41...0x5A).contains(s.value) || (0x61...0x7A).contains(s.value)
    }

    private static func isPlain(_ s: Unicode.Scalar) -> Bool { isAlnum(s) || s == "_" || s == "." || s == "-" }
}

/// Hands out names nobody has yet, ignoring case as `ImportNames.collisionKey` does.
///
/// Each numbered name that turns out to be taken is looked at once: names only ever become taken, so a search goes on where the
/// last one for the same stem stopped. Thousands of files of one name cost as many steps as there are files.
struct UniqueNames {
    /// The most characters a numbered name may have.
    private let maxLength: Int
    private var taken = Set<String>()
    /// Where to go on counting, by the name without its number and the number of digits (which decides how much of a long stem
    /// is left).
    private var next: [String: Int] = [:]
    /// The names looked up: what a test compares with the number of files.
    private(set) var lookups = 0

    init(maxLength: Int = .max) { self.maxLength = maxLength }

    mutating func insert(_ name: String) { insert(key: ImportNames.collisionKey(name)) }
    mutating func insert(key: String) { taken.insert(key) }

    mutating func isTaken(key: String) -> Bool {
        lookups += 1
        return taken.contains(key)
    }

    /// The first of `candidates` that is free, else the last one with `_2`, `_3`, … before its extension. It stays free until it
    /// is inserted.
    mutating func free(_ candidates: [String]) -> String {
        for candidate in candidates where candidate.count <= maxLength && !isTaken(key: ImportNames.collisionKey(candidate)) {
            return candidate
        }
        let base = candidates[candidates.count - 1]
        let ext = base.lastIndex(of: ".").map { String(base[$0...]) } ?? ""
        let stem = String(base.dropLast(ext.count))
        var (first, end, digits) = (2, 10, 1)
        while true {
            let start = String(stem.prefix(max(1, maxLength - ext.count - digits - 1))) + "_"
            let key = "\(digits)/" + ImportNames.collisionKey(start + ext)
            for number in max(first, next[key] ?? first)..<max(end, next[key] ?? end) {
                next[key] = number
                let name = start + String(number) + ext
                if !isTaken(key: ImportNames.collisionKey(name)) { return name }
            }
            next[key] = end
            (first, end, digits) = (end, end * 10, digits + 1)
        }
    }
}
