import Testing
@testable import EditRunKit

@Suite struct ProjectSettingsSummaryTests {
    @Test func anEmptyListReadsAsNone() {
        #expect(ProjectSettingsSummary.count(0) == "None")
        #expect(ProjectSettingsSummary.count(-1) == "None")
    }

    @Test func aNonEmptyListShowsItsCount() {
        #expect(ProjectSettingsSummary.count(3) == "3")
    }

    @Test func theSDKNamesTheVersionAndIsEmptyWithoutOne() {
        #expect(ProjectSettingsSummary.sdk("26.2") == "iOS 26.2")
        #expect(ProjectSettingsSummary.sdk("  ") == "")
    }
}
