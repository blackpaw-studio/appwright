import Foundation
import Testing
@testable import EditRunKit

@MainActor @Suite struct PreviewCrashMarkerTests {
    /// In a folder that doesn't exist yet, as on a first launch.
    private let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-marker-\(UUID().uuidString)").appendingPathComponent("preview-build")

    private func relaunched() -> PreviewCrashMarker { PreviewCrashMarker(file: file) }

    private func cleanUp() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    @Test func aBuildThatNeverEndedIsFoundAtTheNextLaunch() throws {
        defer { cleanUp() }
        let marker = relaunched()
        #expect(!marker.needsResume)
        try marker.buildStarted()
        #expect(!marker.needsResume, "this process hasn't crashed")
        #expect(relaunched().needsResume)

        marker.buildEnded()
        #expect(!relaunched().needsResume)
    }

    @Test func aCrashIsRememberedAcrossLaunchesUntilResume() throws {
        defer { cleanUp() }
        try relaunched().buildStarted()
        #expect(relaunched().needsResume)
        let marker = relaunched()
        #expect(marker.needsResume)

        marker.resumed()
        #expect(!marker.needsResume)
        #expect(!relaunched().needsResume)
    }

    /// One project closes mid-build and another opens: the second finds the compiler busy while the first still runs.
    @Test func theMarkerStaysUntilEveryBuildHasEnded() throws {
        defer { cleanUp() }
        let marker = relaunched()
        try marker.buildStarted()
        try marker.buildStarted()
        marker.buildEnded()
        #expect(relaunched().needsResume)
        marker.buildEnded()
        #expect(!relaunched().needsResume)
    }
}
