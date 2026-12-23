import Testing
import Foundation
@testable import EditRunKit

@Suite struct UntrustedTextTests {
    private static let most = String(repeating: "\u{301}\u{323}", count: UntrustedText.maxMarks / 2)

    @Test func theLimitsAreInclusive() {
        #expect(UntrustedText.isUsable("a" + Self.most + "b" + Self.most))
        #expect(!UntrustedText.isUsable("a" + Self.most + "\u{301}"))
        #expect(UntrustedText.isUsable(String(repeating: "k", count: UntrustedText.maxLength)))
        #expect(!UntrustedText.isUsable(String(repeating: "k", count: UntrustedText.maxLength + 1)))
        #expect(UntrustedText.isUsablePath(String(repeating: "é", count: UntrustedText.maxPathBytes / 2)))
        #expect(!UntrustedText.isUsablePath(String(repeating: "é", count: UntrustedText.maxPathBytes / 2) + "a"))
    }

    /// A length is all it takes to refuse a long text, and copying out the units all it takes to check a short one.
    @Test func checkingNeitherComparesNorHashes() throws {
        let long = try SpyString(String(repeating: "k", count: UntrustedText.maxLength + 1))
        #expect(!UntrustedText.isUsable(long.string))
        #expect(long.touched.isEmpty)
        let short = try SpyString("a" + Self.most + "\u{301}")
        #expect(!UntrustedText.isUsable(short.string))
        #expect(Set(short.touched) == ["getCharacters"])
    }

    private static func json(_ key: String) -> Data { Data(#"{"name":"A","\#(key)":1}"#.utf8) }

    @Test func jsonWithALongRunOfMarksIsRefusedHoweverItIsSpelled() throws {
        let escaped = String(repeating: #"\u0301"#, count: UntrustedText.maxMarks)
        let astral = String(repeating: #"\uD834\uDD67"#, count: UntrustedText.maxMarks)  // U+1D167
        for run in [Self.most, escaped, astral, String(repeating: #"\u0301"#, count: UntrustedText.maxMarks / 2) + Self.most.unicodeScalars.prefix(15).map(String.init).joined()] {
            #expect(UntrustedText.isUsableJSON(Self.json("a" + run)))
            #expect(!UntrustedText.isUsableJSON(Self.json("a" + run + "\u{301}")))
            #expect(!UntrustedText.isUsableJSON(Self.json("a" + run + #"\u0301"#)))
        }
        // A key given twice: whichever the decoder keeps, it has hashed the other.
        #expect(!UntrustedText.isUsableJSON(Data(#"{"a":{"b\#(Self.most)\#(Self.most)":1},"a":2}"#.utf8)))
        #expect(!UntrustedText.isUsableJSON(try #require(#"{"name":"A"}"#.data(using: .utf16LittleEndian))))
    }

    @Test func otherJSONEscapesAreNotMarks() {
        let run = String(repeating: "\\", count: 200) + String(repeating: #"\\u0301"#, count: 100)
        #expect(UntrustedText.isUsableJSON(Self.json(run)))
        #expect(UntrustedText.isUsableJSON(Self.json(String(repeating: #"\n\"\u00e9\u0000"#, count: 100))))
        for broken in [#"\"#, #"\u"#, #"\u12"#, #"\uD834"#, #"\uD834\u"#, #"\uD834\uD834"#, #"\uDD67"#, #"\uzzzz"#] {
            #expect(UntrustedText.isUsableJSON(Data(broken.utf8)))
        }
    }

    @Test func jsonHasASizeLimit() {
        func json(_ bytes: Int) -> Data { Data(("[" + String(repeating: " ", count: bytes - 2) + "]").utf8) }
        #expect(UntrustedText.isUsableJSON(json(UntrustedText.maxJSONBytes)))
        #expect(!UntrustedText.isUsableJSON(json(UntrustedText.maxJSONBytes + 1)))
    }

    @Test func sourceMayNotHaveALongRunOfHashes() {
        func hashes(_ count: Int) -> String { String(repeating: "#", count: count) }
        let raw = hashes(UntrustedText.maxRawHashes)
        #expect(UntrustedText.isUsableSource("let a = \(raw)\"x\"\(raw)"))
        #expect(!UntrustedText.isUsableSource("let a = \(raw)#\"x\"\(raw)#"))
        #expect(UntrustedText.isUsableSource("// \(hashes(UntrustedText.maxHashes))\n//# a \"quote\""))
        #expect(!UntrustedText.isUsableSource("// \(hashes(UntrustedText.maxHashes + 1))"))
        #expect(!UntrustedText.isUsableSource("let a\(Self.most)\u{301} = 1"))
    }

    @Test func aReportedNameIsCut() {
        #expect(UntrustedText.forReport("Ünï.swift") == "Ünï.swift")
        let cut = UntrustedText.forReport(String(repeating: "\u{301}", count: 10_000))
        #expect(cut.unicodeScalars.count == UntrustedText.maxReported + 1 && cut.hasSuffix("…"))
    }
}
