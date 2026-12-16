import Foundation
import Testing
@testable import EditRunKit

@Suite struct GuestPreviewMainDrawnTests {
    @Test func theGeneratedMainPrintsTheDrawnLine() {
        #expect(GuestPreviewMain.source(index: 0).contains(GuestPreviewMain.drawnMarker))
    }

    @Test func aLogWithTheLineHasDrawn() {
        let log = Data("hello\n\(GuestPreviewMain.drawnMarker)\nmore\n".utf8)
        #expect(GuestPreviewMain.hasDrawn(log: log))
    }

    @Test func aLogWithoutItHasNot() {
        #expect(!GuestPreviewMain.hasDrawn(log: Data("hello\n".utf8)))
        #expect(!GuestPreviewMain.hasDrawn(log: Data()))
    }

    @Test func aLineThatOnlyContainsTheMarkerIsNotTheMarker() {
        // The user's own code can print anything; only the whole line counts.
        #expect(!GuestPreviewMain.hasDrawn(log: Data("note: \(GuestPreviewMain.drawnMarker)\n".utf8)))
    }
}
