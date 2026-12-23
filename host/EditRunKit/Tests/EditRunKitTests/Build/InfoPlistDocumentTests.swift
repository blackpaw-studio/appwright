import AgentKit
import Foundation
import Testing
@testable import EditRunKit

/// What the Info screen may do to a file people also write by hand.
@Suite struct InfoPlistDocumentTests {
    private func document(_ body: String) throws -> InfoPlistDocument {
        try InfoPlistDocument(parsing: Data(plistXML("<dict>\(body)</dict>").utf8))
    }

    private func saved(_ document: InfoPlistDocument) throws -> [String: Any]? {
        guard let data = try document.encoded() else { return nil }
        return try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    @Test func keysTheScreenDoesNotShowSurviveAnEdit() throws {
        let before = try document("""
            <key>UISupportedExternalAccessoryProtocols</key><array><string>com.example.accessory</string></array>
            <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
            <key>CFBundleVersion</key><string>9</string>
            <key>ExampleDate</key><date>2026-01-02T03:04:05Z</date>
            """)
        let after = try before.settingUsage("Scans receipts", for: .camera)
            .settingMarketingVersion("2.1")
            .settingOrientations([.portrait], for: .phone)
        let plist = try #require(try saved(after))
        let untouched = plist.filter { before.values[$0.key] != nil }
        #expect(NSDictionary(dictionary: untouched).isEqual(to: before.values))
        #expect(plist.count == before.values.count + 3)
    }

    // MARK: Usage strings

    @Test func aUsageStringIsTrimmedAndClearingItRemovesTheKey() throws {
        let set = InfoPlistDocument().settingUsage("  Scans receipts\u{0}\nand labels \n", for: .camera)
        #expect(set.usageDescriptions == ["NSCameraUsageDescription": "Scans receipts\nand labels"])
        #expect(try set.settingUsage(" \n", for: .camera).encoded() == nil)
    }

    /// A key the list of common ones doesn't have still shows, so it can be edited and removed.
    @Test func aUsageStringOutsideTheListCanBeEdited() throws {
        let key = "NSHomeKitUsageDescription"
        let before = try document("<key>\(key)</key><string>Lights</string>")
        #expect(before.usageDescriptions == [key: "Lights"])
        let after = before.settingUsage(nil, for: try #require(UsagePermission(key: key)))
        #expect(after.usageDescriptions.isEmpty)
        #expect(UsagePermission(key: "CFBundleName") == nil)
    }

    // MARK: Version

    @Test(arguments: ["1", "2.0", "10.4.12"])
    func aVersionNumberIsSaved(version: String) throws {
        #expect(try InfoPlistDocument().settingMarketingVersion(" \(version) ").marketingVersion == version)
    }

    @Test(arguments: ["1.", ".5", "1.2.3.4", "2.0-beta", "one", "1,2", "٢.٠"])
    func anythingElseIsRefused(version: String) {
        #expect(throws: ProjectRootEditError.invalidVersion) { try InfoPlistDocument().settingMarketingVersion(version) }
    }

    @Test func clearingTheVersionRemovesItsKey() throws {
        #expect(try InfoPlistDocument().settingMarketingVersion("2.0").settingMarketingVersion("").encoded() == nil)
    }

    /// The field saves as it is typed in, so a version that ends up invalid must not leave its last valid part behind.
    @Test(arguments: ["2.0-beta", nil] as [String?])
    func anInvalidVersionEndsWithTheOneBefore(original: String?) throws {
        let start = InfoPlistDocument().setting("CFBundleShortVersionString", to: original)
        let typed = ["4", "4.5", "4.5.6", "4.5.6.7"].reduce(start) { $0.typingMarketingVersion($1, over: original) }
        #expect(typed.enteringMarketingVersion("4.5.6.7", over: original).marketingVersion == original)
        #expect(start.typingMarketingVersion("4.5", over: original).marketingVersion == "4.5")
    }

    /// Without its only key the file would go, and the editor would leave its tab, between two keystrokes.
    @Test(arguments: ["2.1", nil] as [String?], ["", " ", "4."])
    func theVersionStaysInTheFileUntilTypingEnds(original: String?, draft: String) throws {
        let start = InfoPlistDocument().setting("CFBundleShortVersionString", to: original)
        let typed = start.typingMarketingVersion("4", over: original).typingMarketingVersion(draft, over: original)
        #expect(try typed.encoded() != nil)
        #expect(typed.typingMarketingVersion("4.5", over: original).marketingVersion == "4.5")
    }

    @Test func aVersionLeftEmptyGoesWhenTypingEnds() {
        let typed = InfoPlistDocument().setting("CFBundleShortVersionString", to: "2.1").typingMarketingVersion("", over: "2.1")
        #expect(typed.enteringMarketingVersion("", over: "2.1").marketingVersion == nil)
    }

    // MARK: Orientations

    @Test func eachDeviceHasItsOwnKeyAndIPadFollowsIPhoneWithoutOne() throws {
        let phone = InfoPlistDocument().settingOrientations([.portrait], for: .phone)
        #expect(phone.values.keys.sorted() == ["UISupportedInterfaceOrientations"])
        #expect(phone.orientations(for: .pad) == nil)
        #expect(phone.padFollowsPhone)

        let both = phone.settingOrientations([.landscapeLeft, .landscapeRight], for: .pad)
        #expect(both.orientations(for: .phone) == [.portrait])
        #expect(both.orientations(for: .pad) == [.landscapeLeft, .landscapeRight])
        #expect(!both.padFollowsPhone)
        #expect(try both.settingOrientations(nil, for: .phone).settingOrientations(nil, for: .pad).encoded() == nil)
    }

    /// iOS reads `~iphone` in place of the plain key, so an edit to the plain one would do nothing.
    @Test func anIPhoneSpecificKeyIsTheOneEdited() throws {
        let before = try document("""
            <key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationLandscapeLeft</string></array>
            <key>UISupportedInterfaceOrientations~iphone</key><array><string>UIInterfaceOrientationPortrait</string></array>
            """)
        #expect(before.orientations(for: .phone) == [.portrait])
        let after = before.settingOrientations([.landscapeRight], for: .phone)
        #expect(after.orientations(for: .phone) == [.landscapeRight])
        #expect(after.values["UISupportedInterfaceOrientations"] as? [String] == ["UIInterfaceOrientationLandscapeLeft"])
    }

    /// The first one is what iOS launches in.
    @Test func addingAnOrientationKeepsTheOrderTheFileHas() throws {
        let before = try document("""
            <key>UISupportedInterfaceOrientations</key>
            <array><string>UIInterfaceOrientationLandscapeRight</string><string>UIInterfaceOrientationPortrait</string></array>
            """)
        #expect(before.settingOrientations([.portrait, .landscapeLeft, .landscapeRight], for: .phone).orientations(for: .phone)
            == [.landscapeRight, .portrait, .landscapeLeft])
    }

    // MARK: Files that can't be edited

    @Test(arguments: ["", "<plist><dict>", plistXML("<array/>"), "{ Key = value; }",
                      plistXML("<dict><key>CFBundleIdentifier</key><true/></dict>")])
    func aFileTheBuildRefusesIsNoDocument(text: String) {
        #expect(throws: InfoPlistError.self) { try InfoPlistDocument(parsing: Data(text.utf8)) }
    }
}

func plistXML(_ body: String) -> String { "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\">\n\(body)\n</plist>\n" }
