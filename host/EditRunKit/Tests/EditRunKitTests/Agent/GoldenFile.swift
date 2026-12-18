import Testing
import Foundation

/// A text fixture under `Tests/EditRunKitTests/Fixtures` that pins output byte for byte. Re-record only for a deliberate
/// change: `GOLDEN_RECORD=1 swift test --filter <suite>` writes the actual text, then the comparison runs as usual.
enum GoldenFile {
    static var isRecording: Bool { ProcessInfo.processInfo.environment["GOLDEN_RECORD"] == "1" }

    static func url(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name)")
    }

    static func read(_ name: String) throws -> String { try String(contentsOf: url(name), encoding: .utf8) }

    /// Fails when the fixture is missing (not recorded yet) or differs, naming the first differing line.
    static func check(_ actual: String, against name: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        if isRecording { try actual.write(to: url(name), atomically: true, encoding: .utf8) }
        let expected = try read(name)
        guard actual != expected else { return }
        let got = actual.components(separatedBy: "\n"), want = expected.components(separatedBy: "\n")
        let line = zip(got, want).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(got.count, want.count)
        let wanted = want.indices.contains(line) ? want[line] : "<end>"
        let gotLine = got.indices.contains(line) ? got[line] : "<end>"
        Issue.record("\(name) differs at line \(line + 1): expected \(wanted), got \(gotLine)", sourceLocation: sourceLocation)
    }

    /// The `=== title ===` sections of a fixture written by `sections(_:)`, by title.
    static func sections(of text: String) -> [String: String] {
        var result: [String: String] = [:]
        for chunk in text.components(separatedBy: "=== ").dropFirst() {
            guard let end = chunk.range(of: " ===\n") else { continue }
            result[String(chunk[..<end.lowerBound])] = String(chunk[end.upperBound...].dropLast())
        }
        return result
    }

    /// Joins titled bodies so `sections(of:)` reads them back; each body ends with exactly one added newline.
    static func sections(_ parts: [(title: String, body: String)]) -> String {
        parts.map { "=== \($0.title) ===\n\($0.body)\n" }.joined()
    }

    /// The four tool-list variants every golden covers.
    static let combinations: [(webSearch: Bool, buildAvailable: Bool)] = [(false, false), (false, true), (true, false), (true, true)]

    static func title(webSearch: Bool, buildAvailable: Bool) -> String { "webSearch=\(webSearch) buildAvailable=\(buildAvailable)" }
}
