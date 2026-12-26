import Testing
@testable import EditRunKit

@Suite struct BuildModeSlotTests {
    @Test func onlyPreviewBuildsGiveWayToForegroundBuilds() {
        #expect(BuildMode.preview(file: "A.swift", index: 0).slotKind == .preview)
        #expect(BuildMode.app.slotKind == .foreground)
        #expect(BuildMode.tests.slotKind == .foreground)
    }

    /// Previews build unasked, so they never go to the network.
    @Test func previewBuildsDoNotDownloadPackages() {
        #expect(!BuildMode.preview(file: "A.swift", index: 0).mayDownloadPackages)
        #expect(BuildMode.app.mayDownloadPackages)
        #expect(BuildMode.tests.mayDownloadPackages)
    }
}
