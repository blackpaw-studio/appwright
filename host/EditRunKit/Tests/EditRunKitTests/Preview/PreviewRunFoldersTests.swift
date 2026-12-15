import Foundation
import Testing
@testable import EditRunKit

@Suite struct PreviewRunFoldersTests {
    @Test func namesAPreviewRunFolderAfterItsBuildNumber() {
        #expect(PreviewRunFolders.name(stamp: "2026", module: "Demo", buildNumber: 7, isPreview: true) == "2026-Demo-preview-b7")
        #expect(PreviewRunFolders.name(stamp: "2026", module: "Demo", buildNumber: 7, isPreview: false) == "2026-Demo-b7")
    }

    @Test func keepsTheNewestThreeAndNeverTheLiveOne() {
        let names = (1...6).map { "2026-0\($0)-Demo-preview-b\($0)" } + ["2026-00-Demo-b1"]
        #expect(PreviewRunFolders.toDelete(names, live: nil) == ["2026-01-Demo-preview-b1", "2026-02-Demo-preview-b2", "2026-03-Demo-preview-b3"])
        #expect(PreviewRunFolders.toDelete(names, live: "2026-01-Demo-preview-b1") == ["2026-02-Demo-preview-b2", "2026-03-Demo-preview-b3"])
    }

    @Test func fewerThanFourDeletesNothing() {
        #expect(PreviewRunFolders.toDelete(["a-preview-b1", "b-preview-b2", "c-preview-b3"], live: nil).isEmpty)
    }
}
