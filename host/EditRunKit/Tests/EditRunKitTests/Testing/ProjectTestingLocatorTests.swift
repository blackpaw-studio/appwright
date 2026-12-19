import Testing
import Foundation
@testable import EditRunKit

/// `ProjectTestingLocator` asks the project's own SDK for Testing, so a project on an SDK without it is unavailable
/// before anything builds (`TestRun` checks the locator first).
@Suite struct ProjectTestingLocatorTests {
    static let pin = SDKCatalog.Pin(sdkName: "iphoneos", sdkVersion: "99.0", indexSHA256: String(repeating: "b", count: 64), resourceName: "t")
    static let layout = ToolchainLayout(resources: URL(fileURLWithPath: "/nonexistent"), frameworks: URL(fileURLWithPath: "/nonexistent"),
                                        sdks: SDKLocator(sdkRoot: URL(fileURLWithPath: "/nonexistent"), bundleResources: URL(fileURLWithPath: "/nonexistent")),
                                        runtimeCache: URL(fileURLWithPath: "/nonexistent"),
                                        testingPin: pin)

    @Test func aProjectWhoseSDKHasNoTestingIsUnavailableAndNamesBothSDKs() async throws {
        let project = UUID()
        let locator = ProjectTestingLocator(layout: Self.layout, platform: .simulator, projectSDK: { $0 == project ? "98.0" : nil })
        let reason = try #require(await locator.locate(projectID: project).unavailableReason)
        #expect(reason.contains("iOS SDK 98.0") && reason.contains("iOS SDK 99.0"))
    }

    @Test func aProjectWhoseSettingsCantBeReadIsUnavailable() async {
        let locator = ProjectTestingLocator(layout: Self.layout, platform: .simulator, projectSDK: { _ in nil })
        #expect(await locator.locate(projectID: UUID()) == .missing(detail: "the project's settings couldn't be read"))
    }
}
