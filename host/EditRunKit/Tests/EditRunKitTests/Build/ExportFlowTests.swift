import Testing
import Foundation
@testable import EditRunKit

@Suite struct ExportFlowTests {
    private let build = ExportFlow.BuildInfo(number: 7, date: Date(timeIntervalSince1970: 1_700_000_000))
    private let file = URL(fileURLWithPath: "/tmp/App.ipa")

    private func inspected(_ freshness: ExportFreshness, build: ExportFlow.BuildInfo? = nil) -> ExportFlow {
        var flow = ExportFlow()
        send(&flow, .inspected(build: build ?? self.build, freshness: freshness), accepted: true)
        return flow
    }
    private func controls(_ flow: ExportFlow) -> [ExportFlow.Control?] { [flow.primary, flow.secondary] }
    private func enabled(_ action: ExportFlow.Action) -> ExportFlow.Control { .init(action: action, isEnabled: true) }

    /// `#expect` can't wrap a mutating call, so the result is checked here.
    private func send(_ flow: inout ExportFlow, _ event: ExportFlow.Event, accepted: Bool, _ note: Comment? = nil,
                      sourceLocation: SourceLocation = #_sourceLocation) {
        let applied = flow.reduce(event)
        #expect(applied == accepted, note, sourceLocation: sourceLocation)
    }

    // MARK: Freshness

    @Test func freshnessComparesDigestsAndNeverGuesses() {
        #expect(ExportFreshness.compare(recorded: "a", current: "a") == .upToDate)
        #expect(ExportFreshness.compare(recorded: "a", current: "b") == .changed)
        #expect(ExportFreshness.compare(recorded: nil, current: "b") == .unknown)
        #expect(ExportFreshness.compare(recorded: "a", current: nil) == .unknown)
        #expect(ExportFreshness.compare(recorded: nil, current: nil) == .unknown)
    }

    // MARK: The table

    @Test func checkingOffersOnlyADisabledExport() {
        let flow = ExportFlow()
        #expect(flow.freshness == .checking)
        #expect(flow.primary == .init(action: .export, isEnabled: false))
        #expect(flow.secondary == nil)
        #expect(!flow.claimsUpToDate)
    }

    @Test func upToDateExportsAndOffersNothingElse() {
        let flow = inspected(.upToDate)
        #expect(controls(flow) == [enabled(.export), nil])
        #expect(flow.claimsUpToDate)
        #expect(!flow.hasChangesSinceBuild)
    }

    @Test func changedMakesRebuildPrimaryAndKeepsTheOldBuildExportable() {
        let flow = inspected(.changed)
        #expect(controls(flow) == [enabled(.rebuildAndExport), enabled(.export)])
        #expect(flow.hasChangesSinceBuild)
        #expect(!flow.claimsUpToDate)
    }

    @Test func unknownNeverClaimsUpToDateAndOffersRebuildSecond() {
        let flow = inspected(.unknown)
        #expect(controls(flow) == [enabled(.export), enabled(.rebuildAndExport)])
        #expect(!flow.claimsUpToDate)
        #expect(!flow.hasChangesSinceBuild)
        let undated = inspected(.unknown, build: .init(number: 7, date: nil))
        #expect(undated.build?.date == nil)
        #expect(!undated.claimsUpToDate)
    }

    @Test func noSnapshotOffersOnlyRebuild() {
        var flow = ExportFlow()
        send(&flow, .inspected(build: nil, freshness: .unknown), accepted: true)
        #expect(flow.hasSnapshot == false)
        #expect(controls(flow) == [enabled(.rebuildAndExport), nil])
    }

    // MARK: Rebuild

    @Test func rebuildingShowsPhaseTextWithNoControls() {
        var flow = inspected(.changed)
        send(&flow, .perform(.rebuildAndExport), accepted: true)
        #expect(flow.activity == .rebuilding(ExportFlow.initialPhaseText))
        #expect(flow.isBusy)
        #expect(controls(flow) == [nil, nil])
        send(&flow, .rebuildPhase("Linking"), accepted: true)
        #expect(flow.activity == .rebuilding("Linking"))
    }

    @Test func aFailedRebuildKeepsTheOldBuildExportable() {
        var flow = inspected(.changed)
        _ = flow.reduce(.perform(.rebuildAndExport))
        send(&flow, .rebuildFailed("The build failed with 2 errors."), accepted: true)
        #expect(flow.activity == .rebuildFailed("The build failed with 2 errors."))
        #expect(controls(flow) == [enabled(.rebuildAndExport), enabled(.export)])
        #expect(flow.build == build)
        send(&flow, .perform(.export), accepted: true)
        #expect(flow.activity == .exporting)
    }

    @Test func aSuccessfulRebuildMovesToExportingWithTheNewBuild() {
        var flow = inspected(.changed)
        _ = flow.reduce(.perform(.rebuildAndExport))
        let fresh = ExportFlow.BuildInfo(number: 8, date: Date(timeIntervalSince1970: 1_700_000_500))
        send(&flow, .rebuilt(build: fresh, freshness: .upToDate), accepted: true)
        #expect(flow.activity == .exporting)
        #expect(flow.build == fresh)
        #expect(flow.freshness == .upToDate)
    }

    // MARK: Export

    @Test func exportEndsReadyOrFailedAndAFailedExportCanRetry() {
        var flow = inspected(.upToDate)
        send(&flow, .perform(.export), accepted: true)
        #expect(flow.isBusy)
        send(&flow, .exportFailed("No space."), accepted: true)
        #expect(flow.activity == .exportFailed("No space."))
        #expect(controls(flow) == [enabled(.export), nil])
        send(&flow, .perform(.export), accepted: true)
        send(&flow, .exportSucceeded(file), accepted: true)
        #expect(flow.activity == .ready(file))
        #expect(controls(flow) == [nil, nil])
        #expect(!flow.isBusy)
    }

    // MARK: Guards

    @Test func doubleTapsAreIgnored() {
        var flow = inspected(.changed)
        send(&flow, .perform(.rebuildAndExport), accepted: true)
        send(&flow, .perform(.rebuildAndExport), accepted: false)
        send(&flow, .perform(.export), accepted: false)
        #expect(flow.activity == .rebuilding(ExportFlow.initialPhaseText))
    }

    @Test func nothingStartsBeforeTheInspectionFinishes() {
        var flow = ExportFlow()
        send(&flow, .perform(.export), accepted: false)
        send(&flow, .perform(.rebuildAndExport), accepted: false)
        #expect(flow.activity == .idle)
    }

    @Test func anActionTheSheetDoesNotOfferIsRefused() {
        var flow = inspected(.upToDate)
        send(&flow, .perform(.rebuildAndExport), accepted: false)
        var noSnapshot = ExportFlow()
        _ = noSnapshot.reduce(.inspected(build: nil, freshness: .unknown))
        send(&noSnapshot, .perform(.export), accepted: false)
    }

    @Test func eventsOutOfOrderAreIgnored() {
        var flow = inspected(.changed)
        send(&flow, .rebuildPhase("Linking"), accepted: false)
        send(&flow, .rebuildFailed("x"), accepted: false)
        send(&flow, .exportSucceeded(file), accepted: false)
        send(&flow, .rebuilt(build: build, freshness: .upToDate), accepted: false)
        send(&flow, .inspected(build: build, freshness: .upToDate), accepted: false, "a finished inspection isn't redone")
        #expect(flow.activity == .idle)
    }

    /// A guest's full-screen cover presented over the sheet makes it disappear without anyone dismissing it.
    @Test func aCoverOverTheSheetDoesNotCancelIt() {
        var flow = inspected(.changed)
        send(&flow, .perform(.rebuildAndExport), accepted: true)
        send(&flow, .dismissed(isCovered: true), accepted: false)
        #expect(!flow.isCancelled)
        // The cover goes away and the rebuild finishes: the flow carries on.
        send(&flow, .rebuilt(build: build, freshness: .upToDate), accepted: true)
        #expect(flow.activity == .exporting)
        send(&flow, .exportSucceeded(file), accepted: true)
        #expect(flow.activity == .ready(file))
    }

    @Test func aCoverOverAnIdleSheetLeavesItsButtonsWorking() {
        var flow = inspected(.upToDate)
        send(&flow, .dismissed(isCovered: true), accepted: false)
        #expect(flow.primary == enabled(.export))
        send(&flow, .perform(.export), accepted: true)
    }

    @Test func eventsAfterCancelAreIgnored() {
        var flow = inspected(.changed)
        _ = flow.reduce(.perform(.rebuildAndExport))
        send(&flow, .dismissed(isCovered: false), accepted: true)
        #expect(flow.isCancelled)
        send(&flow, .rebuilt(build: build, freshness: .upToDate), accepted: false)
        send(&flow, .exportSucceeded(file), accepted: false)
        send(&flow, .perform(.export), accepted: false)
        #expect(flow.activity == .rebuilding(ExportFlow.initialPhaseText))
    }
}
