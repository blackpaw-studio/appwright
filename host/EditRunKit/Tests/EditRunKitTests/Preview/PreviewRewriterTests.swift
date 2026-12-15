import Foundation
import Testing
@testable import EditRunKit

@Suite struct PreviewRewriterTests {
    private func rewrite(_ source: String) -> String {
        PreviewRewriter.rewrite(source, blocks: PreviewScanner.scan(source)).text
    }

    private func lines(_ text: String) -> [String] { text.components(separatedBy: "\n") }

    @Test func aFileWithoutPreviewsIsByteIdentical() {
        let source = "import SwiftUI\r\n// #Preview { A() }\nlet s = \"#Preview { é }\"\n\n"
        #expect(Array(rewrite(source).utf8) == Array(source.utf8))
    }

    @Test func aPlainPreviewBecomesACallableRootWithItsBodyUnchanged() {
        let source = """
        import SwiftUI
        private struct A: View { var body: some View { Text("a") } }

        #Preview("Named", traits: .sizeThatFits) {
            let x = 1
            A().padding(CGFloat(x)) // keep }
        }
        let after = 1
        """
        let out = rewrite(source)
        #expect(!out.contains("#Preview"))
        #expect(out.contains("\n    let x = 1\n    A().padding(CGFloat(x)) // keep }\n"))
        #expect(out.contains("enum \(PreviewRewriter.typeName(index: 0)) "))
        // Everything outside the block is untouched, on its own line.
        #expect(lines(out).count == lines(source).count)
        #expect(lines(out)[0...2] == lines(source)[0...2])
        #expect(lines(out)[4...5] == lines(source)[4...5])
        #expect(lines(out).last == "let after = 1")
    }

    @Test func everyPreviewInTheFileGetsItsOwnIndex() {
        let out = rewrite("#Preview { A() }\n#Preview(\"B\") { B() }\n#Preview { C() }")
        for index in 0..<3 { #expect(out.contains("enum \(PreviewRewriter.typeName(index: index)) ")) }
        #expect(lines(out)[1].contains(" B() "))
    }

    @Test func multilineArgumentsKeepTheirLines() {
        let source = "#Preview(\n  \"Tall\",\n  traits: .portrait\n)\n{\n    A()\n}\nlet last = 1"
        let out = lines(rewrite(source))
        #expect(out.count == lines(source).count)
        #expect(out[5] == "    A()")
        #expect(out[7] == "let last = 1")
    }

    @Test func leadingAvailabilityStaysAttachedToTheOneDeclaration() {
        for body in ["A()", "@Previewable @State var on = false\n    Toggle(\"\", isOn: $on)"] {
            let out = rewrite("@available(iOS 18, *)\n#Preview {\n    \(body)\n}")
            let first = lines(out)[1]
            #expect(lines(out)[0] == "@available(iOS 18, *)")
            #expect(first.hasPrefix("enum "))
            // One top-level declaration, so the attribute covers all of it.
            #expect(SwiftLexer(out).lexemes().reduce(0) { $0 + $1.bracketDelta } == 0)
            #expect(out.hasSuffix("}"))
        }
    }

    @Test func previewableDeclarationsBecomeMembersAndTheRestBecomesTheBody() {
        let source = """
        #Preview("Toggle") {
            @Previewable @State var on = false // starts off
            @Previewable @State var items: [String] = [
                "a",
                "b",
            ]
            let count = items.count
            Toggle("\\(count)", isOn: $on)
        }
        """
        let out = rewrite(source)
        #expect(!out.contains("@Previewable"))
        // Members sharing a line need a `;` between them, or the compiler rejects the second.
        #expect(lines(out)[0].contains("} } ; struct "))
        #expect(lines(out).count == lines(source).count)
        // Columns hold too: the attribute is blanked, not removed.
        #expect(lines(out)[1].hasPrefix(lines(source)[1].prefix(4) + String(repeating: " ", count: 12) + " @State var on = false"))
        #expect(lines(out)[1].hasSuffix("// starts off"))
        #expect(lines(out)[3...4] == lines(source)[3...4])
        #expect(lines(out)[5].contains("] ; var body: some SwiftUI.View {"))
        #expect(lines(out)[6...7] == lines(source)[6...7])
    }

    @Test(arguments: [
        "@Previewable @State var m = Model()\n        .named(\"x\")\n        .ready()",
        "@Previewable @State var m = {\n        Model()\n    }()",
        "@Previewable @State var m: Int =\n        3",
        "@Previewable @State var m = 1\n        + 2",
        "@Previewable @State var m = isBig ? 1\n        : 2",
        "@Previewable @State var m = 1 +\n        2",
        "@Previewable\n    @State\n    var m = 3",
        "@Previewable @State var m = \"\"\"\n    two\n    \"\"\"",
        "@Previewable @Environment(\\.colorScheme) var m",
        "@Previewable @State var m: (Int,\n        Int) = (1, 2)",
    ])
    func aMultilineInitializerStaysWhole(declaration: String) {
        let source = "#Preview {\n    \(declaration)\n    Text(\"\\(m)\")\n}"
        let out = rewrite(source)
        let blanked = declaration.replacingOccurrences(of: "@Previewable", with: String(repeating: " ", count: 12))
        #expect(out.contains(blanked + " ; var body: some SwiftUI.View {\n    Text("))
        #expect(lines(out).count == lines(source).count)
    }

    @Test func declarationsOnOneLineSplitAtTheSemicolon() {
        let out = rewrite("#Preview { @Previewable @State var a = 1; @Previewable @State var b = 2; Text(\"\\(a + b)\") }")
        #expect(out.contains("@State var b = 2; var body: some SwiftUI.View { Text("))
    }

    @Test func previewableInAStringOrCommentIsNotADeclaration() {
        let out = rewrite("#Preview {\n    // @Previewable @State var x = 1\n    Text(\"@Previewable\")\n}")
        #expect(!out.contains("var body"))
        #expect(out.contains("// @Previewable @State var x = 1"))
    }

    @Test func everyPrefixOfAPreviewableBodyRewritesWithoutCrashing() {
        let source = "#Preview { @Previewable @State var a: [Int] = [1].map { $0 }\n @Previewable let b = \"\\(1)\" ; Text(\"\") }"
        for end in 0...source.count {
            let half = String(source.prefix(end))
            #expect(lines(rewrite(half)).count == lines(half).count)
            #expect(lines(rewrite(half + " }")).count == lines(half).count)
        }
    }

    @Test func crlfSourcesKeepTheirLineEndings() {
        let out = rewrite("import SwiftUI\r\n#Preview(\r\n\"A\")\r\n{\r\n  A()\r\n}\r\n")
        #expect(out.components(separatedBy: "\r\n").count == 7)
        #expect(out.components(separatedBy: "\r\n")[4] == "  A()")
    }

    /// Blocks from an older version of the text must not slice out of bounds.
    @Test func staleBlocksAreIgnored() {
        let blocks = PreviewScanner.scan("let a = 1\n#Preview { A() }")
        #expect(PreviewRewriter.rewrite("let a", blocks: blocks).text == "let a")
    }
}
