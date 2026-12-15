import Testing
@testable import EditRunKit

/// Every "traps" case was seen to kill Apple's SwiftUI macro plugin; every "safe" case was seen to leave it running.
@Suite struct MacroTrapTests {
    @Test("flags an @State variable with no type and no value", arguments: [
        "@State var a", "@State private var a", "@State private(set) var a", "@SwiftUI.State var a", "@State() var a",
        "@State @MainActor var a", "@MainActor @State var a", "@State\n  var a", "@State var a // c", "@State var a;", "@State var `in`",
        "@State var a { 1 }", "@State var a?", "@State static var a", "@State var a\n  @State var b = 1", "@Previewable @State var a",
    ])
    func flagsUntyped(declaration: String) {
        #expect(MacroTraps.scan(view(with: declaration), file: "V.swift").count == 1)
    }

    @Test("leaves declarations the plugin survives to the compiler", arguments: [
        "@State var a = 1", "@State var a=1", "@State var a: Int", "@State var a:", "@State var a =", "@State var a\n  = 1",
        "@State var a // c\n  : Int", "@State /* var x */ var a = 1", "@State(initialValue: 3) var a", "@State var a, b: Int",
        "@State var (a, b) = (1, 2)", "@State var _", "@State var", "@State let a", "@State func a() {}", "@State",
        "@FocusState var a", "@Environment(\\.colorScheme) var a", "@Other.State var a", "// @State var a", "let s = \"@State var a\"",
    ])
    func leavesTheRest(declaration: String) {
        #expect(MacroTraps.scan(view(with: declaration), file: "V.swift").isEmpty)
    }

    @Test("flags a #Preview whose brackets aren't closed", arguments: [
        "#Preview {", "#Preview(\"A\") {\n  Text(\"a\")\n", "#Preview(\"A\"", "#Preview {\n  Text(\"a\"\n}", "#Preview {\n  VStack {\n}\n",
    ])
    func flagsUnclosedPreviews(preview: String) {
        #expect(MacroTraps.scan("import SwiftUI\n" + preview, file: "V.swift").map(\.line) == [2])
    }

    @Test("leaves other previews to the compiler", arguments: [
        "#Preview { Tex }", "#Preview", "#Preview(body: { Text(\"a\") })", "#Preview(\"W\", as: .systemSmall) { W() } timeline: { E() }",
        "#Preview { Text(\"}\") /* { */ }", "// #Preview {", "let s = \"#Preview {\"",
    ])
    func leavesClosedPreviews(preview: String) {
        #expect(MacroTraps.scan("import SwiftUI\n" + preview, file: "V.swift").isEmpty)
    }

    @Test func pointsAtTheName() {
        let found = MacroTraps.scan("import SwiftUI\nstruct V: View {\n  @State private var é, b: Int\n  @State private var tap\n}", file: "V.swift")
        #expect(found.map(\.line) == [4])
        #expect(found.map(\.column) == [22])
        #expect(found.first?.severity == .error)
        #expect(found.first?.file == "V.swift")
    }

    @Test func flagsOneAtTheEndOfACutOffFile() {
        #expect(MacroTraps.scan("struct V: View {\n  @State var ta", file: "V.swift").count == 1)
    }

    private func view(with declaration: String) -> String { "struct V: View {\n  \(declaration)\n  var body: some View { Text(\"\") }\n}\n" }
}
