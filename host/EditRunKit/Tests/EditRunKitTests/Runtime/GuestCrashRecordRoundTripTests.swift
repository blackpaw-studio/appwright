import Testing
import Foundation
import AgentKit
@testable import EditRunKit

/// What the guest's crash writer produces, AgentKit's parser reads back.
@Suite struct GuestCrashRecordRoundTripTests {
    @Test func writtenRecordsRoundTripThroughTheParser() throws {
        let signal = GuestCrashRecordWriter.signalRecord(signal: 5, name: "SIGTRAP", address: "0x1f", frames: ["0 App 0x1 f", "1 App 0x2 g"])
        let report = try #require(GuestCrashParser.parse(crash: Data(signal.utf8), log: Data("Fatal error: nil\n".utf8)))
        #expect(report.kind == .signal && report.signal == 5 && report.name == "SIGTRAP")
        #expect(report.faultAddress == "0x1f")
        #expect(report.frames == ["0 App 0x1 f", "1 App 0x2 g"])
        let exception = GuestCrashRecordWriter.exceptionRecord(name: "NSRangeException", reason: "a\nb", frames: ["0 x"])
        let parsed = try #require(GuestCrashParser.parse(crash: Data(exception.utf8), log: nil))
        #expect(parsed.kind == .exception && parsed.reason == "a\nb" && parsed.name == "NSRangeException")
    }
}
