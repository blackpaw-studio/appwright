import Testing
@testable import EditRunKit

/// Counted sentences come from catalog plural variations, so each is checked at one and two.
@Suite struct PluralTextTests {
    @Test func projectsUsingAnSDK() {
        #expect(SDKChoices.usedByText(["A"]) == "Used by 1 project: A")
        #expect(SDKChoices.usedByText(["A", "B"]) == "Used by 2 projects: A, B")
    }

    @Test func importCounts() {
        #expect(counts(sources: 1, assets: 1, packages: 1) == "1 Swift file, 1 asset, 1 package")
        #expect(counts(sources: 2, assets: 0, packages: 2) == "2 Swift files, 0 assets, 2 packages")
    }

    private func counts(sources: Int, assets: Int, packages: Int) -> String {
        var report = ImportReport()
        report.sourceCount = sources
        report.assetCount = assets
        report.packageCount = packages
        return report.countsLine
    }

    @Test func assetsMovedOutsideResources() {
        #expect(ImportReport.Warning.assetsOutsideResources(1).text
                == "1 file outside Resources/ and Assets/ went to the top of Assets/.")
        #expect(ImportReport.Warning.assetsOutsideResources(2).text
                == "2 files outside Resources/ and Assets/ went to the top of Assets/.")
    }
}
