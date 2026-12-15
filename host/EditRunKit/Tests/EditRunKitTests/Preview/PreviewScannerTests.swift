import Foundation
import Testing
@testable import EditRunKit

@Suite struct PreviewScannerTests {
    private func body(_ block: PreviewBlock, in source: String) -> String {
        String(decoding: Array(source.utf8)[block.bodyRange], as: UTF8.self)
    }

    private func macro(_ block: PreviewBlock, in source: String) -> String {
        String(decoding: Array(source.utf8)[block.macroRange], as: UTF8.self)
    }

    @Test func findsNamedAndUnnamedPreviewsInSourceOrder() throws {
        let source = """
        import SwiftUI
        struct A: View { var body: some View { Text("é 👋") } }
        #Preview("First") { A() }

        #Preview {
            A()
        }
        #Preview("Quote \\"x\\"") { A() }
        """
        let blocks = PreviewScanner.scan(source)
        #expect(blocks.map(\.index) == [0, 1, 2])
        #expect(blocks.map(\.name) == ["First", nil, "Quote \"x\""])
        #expect(blocks.map(\.line) == [3, 5, 8])
        #expect(blocks.map { body($0, in: source) } == [" A() ", "\n    A()\n", " A() "])
        #expect(macro(try #require(blocks.first), in: source) == "#Preview(\"First\") { A() }")
    }

    @Test func traitsAndMultilineArgumentsAreAcceptedAndIgnored() {
        let source = """
        #Preview("Wide", traits: .landscapeLeft, .sizeThatFits) { A() }
        #Preview(traits: .fixedLayout(width: 10, height: 10)) { B() }
        #Preview(
            "Tall", // a ) in a comment
            traits: .portrait
        )
        { C() }
        """
        let blocks = PreviewScanner.scan(source)
        #expect(blocks.map(\.name) == ["Wide", nil, "Tall"])
        #expect(blocks.map { body($0, in: source) } == [" A() ", " B() ", " C() "])
    }

    @Test func aComputedNameIsUnnamed() {
        #expect(PreviewScanner.scan(#"#Preview("Item \(n)") { A() }"#).map(\.name) == [nil])
        #expect(PreviewScanner.scan(##"#Preview(#"Raw \n"#) { A() }"##).map(\.name) == [#"Raw \n"#])
    }

    @Test func previewsInCommentsAndStringsAreIgnored() {
        let source = ##"""
        // #Preview { A() }
        /* #Preview { A() } /* nested */ #Preview { A() } */
        let a = "#Preview { A() }"
        let b = """
        #Preview { A() }
        """
        let c = #"#Preview { "quoted" }"#
        #Preview { Real() }
        """##
        let blocks = PreviewScanner.scan(source)
        #expect(blocks.map { body($0, in: source) } == [" Real() "])
        #expect(blocks.first?.line == 8)
    }

    @Test(arguments: [
        #" Text("}") "#,
        #" Text("\(items.map { "}" }.joined())") "#,
        ##" Text(#"} \(x) " \#(y { "}" }) "#) "##,
        " Text(x) // }\n",
        " /* } */ Text(x) ",
        " Text(\"\"\"\n } \" }\n \"\"\") ",
        #" Text(s.firstMatch(of: /"}/) == nil ? "a" : "b") "#,
        " Text(\"\\(a / b)\") ; let c = a / b / c ",
        " VStack { HStack { A() } } ",
    ])
    func bracesInLiteralsAndCommentsDontEndABody(text: String) {
        let source = "#Preview {\(text)}\n#Preview(\"After\") { B() }"
        let blocks = PreviewScanner.scan(source)
        #expect(blocks.map { body($0, in: source) } == [text, " B() "])
    }

    @Test func lookalikesDontMatch() {
        #expect(PreviewScanner.scan("#Previewable { A() }\n#PreviewFoo { A() }\n#preview { A() }\nPreview { A() }").isEmpty)
    }

    /// A widget preview (`as:`) renders a timeline, not a view, so there's nothing to host.
    @Test func widgetPreviewsAreSkippedAndDontTakeAnIndex() {
        let source = "#Preview(as: .systemSmall) { MyWidget() } timeline: { Entry() }\n#Preview { A() }"
        let blocks = PreviewScanner.scan(source)
        #expect(blocks.map(\.index) == [0])
        #expect(blocks.map(\.line) == [2])
    }

    @Test func anUnterminatedBodyYieldsNoBlockButALaterPreviewIsStillFound() {
        #expect(PreviewScanner.scan("#Preview { VStack { A() ").isEmpty)
        #expect(PreviewScanner.scan("#Preview").isEmpty)
        #expect(PreviewScanner.scan("#Preview(\"a").isEmpty)
        let source = "#Preview { VStack { A()\n#Preview(\"Good\") { B() }"
        #expect(PreviewScanner.scan(source).map(\.name) == ["Good"])
    }

    /// Every prefix of a file is a state the editor passes through while typing.
    @Test func everyPrefixOfAFileScansWithoutCrashing() {
        let source = ##"#Preview("N \(a("x"))", traits: .a) { Text("""\#n \(b) }\#n""") /* } */; let r = /[}"]/ ; Text(#"\#(c)"#) }"##
        for end in 0...source.count { _ = PreviewScanner.scan(String(source.prefix(end))) }
        #expect(PreviewScanner.scan(source).count <= 1)
    }

    /// Unclosed interpolations used to be the way to make a naive rescan exponential.
    @Test(.timeLimit(.minutes(1))) func manyUnclosedInterpolationsStayFast() {
        let source = String(repeating: "Text(\"\\(a { \n", count: 400) + String(repeating: "\"\"\"\n\\(b {\n", count: 400)
        #expect(PreviewScanner.scan("#Preview {\n" + source).isEmpty)
    }

    @Test func crlfLinesCountOnce() {
        #expect(PreviewScanner.scan("import SwiftUI\r\n\r\n#Preview { A() }").map(\.line) == [3])
    }
}
