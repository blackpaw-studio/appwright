import Foundation
import Testing
@testable import EditRunKit

/// What a preview build does with the user's files before the compiler sees them.
@Suite struct PreviewSnapshotTests {
    private func snapshot(_ text: String, index: Int, other: String = "import SwiftUI\n") throws -> [URL] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PreviewSnapshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        let project = try store.create(name: "Tips")
        try store.replaceSources(of: project.id, with: [(name: "App.swift", contents: text), (name: "Other.swift", contents: other)])
        return try store.snapshotSources(of: project.id, to: root.appendingPathComponent("snap"), mode: .preview(file: "App.swift", index: index))
    }

    private func unclosed(line: Int, file: String = "App.swift") -> PreviewSnapshotError {
        .halfTyped([Diagnostic(file: file, line: line, column: 1, severity: .error, message: MacroTraps.unclosedMessage)])
    }

    @Test func aSelectedPreviewThatIsntClosedIsACompileErrorAtThatPreview() {
        #expect(throws: unclosed(line: 3)) { try snapshot("import SwiftUI\n#Preview { A() }\n#Preview {\n  B()\n", index: 1) }
        #expect(throws: unclosed(line: 1)) { try snapshot("#Preview {\n  A()\n", index: 0) }
    }

    @Test func anEarlierPreviewThatIsntClosedIsReportedInsteadOfAShiftedIndex() {
        #expect(throws: unclosed(line: 1)) { try snapshot("#Preview {\n  A()\n#Preview { B() }\n", index: 1) }
    }

    @Test func halfTypedCodeInAnotherFileIsReportedThere() {
        #expect(throws: unclosed(line: 2, file: "Other.swift")) { try snapshot("#Preview { A() }", index: 0, other: "import SwiftUI\n#Preview {") }
    }

    @Test func aPreviewThatIsGoneIsStillMissing() {
        #expect(throws: PreviewSnapshotError.previewMissing(file: "App.swift")) { try snapshot("#Preview { A() }", index: 1) }
    }
}
