import Foundation
import Testing
@testable import EditRunKit

@Suite struct EntitlementsDocumentTests {
    private static let groupsKey = "com.apple.security.application-groups"
    private static let gameCenterKey = "com.apple.developer.game-center"

    private func document(_ body: String) throws -> EntitlementsDocument {
        try EntitlementsDocument(parsing: Data(plistXML("<dict>\(body)</dict>").utf8))
    }

    @Test func keysTheScreenDoesNotShowSurviveAnEdit() throws {
        let before = try document("""
            <key>com.apple.developer.healthkit</key><true/>
            <key>get-task-allow</key><true/>
            <key>ExampleCount</key><integer>3</integer>
            """)
        let after = try before.settingGameCenter(true).settingAppGroups(["group.com.example.app"])
        let saved = try EntitlementsDocument(parsing: try #require(try after.encoded()))
        #expect(saved.hasGameCenter)
        #expect(saved.appGroups == ["group.com.example.app"])
        let untouched = saved.values.filter { before.values[$0.key] != nil }
        #expect(NSDictionary(dictionary: untouched).isEqual(to: before.values))
    }

    @Test func turningEverythingOffLeavesNothingToSave() throws {
        let set = try EntitlementsDocument().settingGameCenter(true).settingAppGroups(["group.a"])
        #expect(try set.settingGameCenter(false).settingAppGroups([]).encoded() == nil)
    }

    @Test(arguments: ["", "group.", "com.example.app", "group.a b", "group..a", "group.a.", "group.é", "group.<a>", "Group.a"])
    func anInvalidAppGroupIsRefused(group: String) {
        #expect(throws: ProjectRootEditError.invalidAppGroup) { try EntitlementsDocument().settingAppGroups([group]) }
    }

    /// Only what is being added is checked: an odd one in the file doesn't block the rest of the list.
    @Test func aHandWrittenGroupStaysWhenAnotherIsAddedAndRepeatsAreDropped() throws {
        let before = try document("<key>\(Self.groupsKey)</key><array><string>$(TEAM).shared</string></array>")
        let after = try before.settingAppGroups(["$(TEAM).shared", "group.a", "group.a"])
        #expect(after.appGroups == ["$(TEAM).shared", "group.a"])
    }

    /// The signer drops a number, so 1 isn't on; turning it on writes a real Boolean.
    @Test func gameCenterIsOnlyOnAsABoolean() throws {
        let before = try document("<key>\(Self.gameCenterKey)</key><integer>1</integer>")
        #expect(!before.hasGameCenter)
        #expect(before.settingGameCenter(true).hasGameCenter)
    }

    @Test func aMalformedFileIsNoDocument() {
        #expect(throws: EntitlementsError.malformed) { try EntitlementsDocument(parsing: Data("<plist><dict>".utf8)) }
        #expect(throws: EntitlementsError.notADictionary) { try EntitlementsDocument(parsing: Data(plistXML("<array/>").utf8)) }
    }
}
