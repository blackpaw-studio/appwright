import Testing
import Foundation
@testable import EditRunKit

@Suite struct EntitlementsPolicyTests {
    private static let groups = "com.apple.security.application-groups"

    private func xml(_ object: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
    }

    private func kept(_ plan: EntitlementsPlan) throws -> NSDictionary {
        let data = try #require(plan.kept)
        #expect(data.starts(with: Data("<?xml".utf8)))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary)
    }

    @Test func realEntitlementsSurviveUnchanged() throws {
        let entitlements: [String: Any] = [
            Self.groups: ["group.studio.blackpaw.probe"], "com.apple.developer.game-center": true, "inter-app-audio": false,
            "com.apple.developer.icloud-services": "CloudKit", "com.apple.developer.nested": ["a": ["b": ["é ü 日本"]]],
        ]
        let plan = try EntitlementsPolicy.plan(xml(entitlements))
        #expect(plan.dropped.isEmpty)
        #expect(try kept(plan) == entitlements as NSDictionary)
    }

    @Test(arguments: [
        ("get-task-allow", EntitlementsPlan.DropReason.signerDecides),
        ("platform-application", .appleOnly),
        ("com.apple.private.security.no-sandbox", .appleOnly),
    ])
    func aDeniedKeyIsDroppedWithItsReason(key: String, reason: EntitlementsPlan.DropReason) throws {
        let plan = try EntitlementsPolicy.plan(xml([key: true, Self.groups: ["group.a"]] as [String: Any]))
        #expect(plan.dropped == [.init(key: key, reason: reason)])
        #expect(try kept(plan) == [Self.groups: ["group.a"]] as NSDictionary)
    }

    /// The signer asserts on these or writes them wrong, at any depth. 1 and 0 must not pass as booleans.
    @Test func valuesTheSignerCannotEncodeAreDropped() throws {
        let bad: [String: Any] = [
            "zero": 0, "one": 1, "negative": -1, "real": 1.5, "date": Date(timeIntervalSince1970: 0), "data": Data([1]),
            "inList": ["ok", 0], "inDictionary": ["ok": true, "bad": Date(timeIntervalSince1970: 0)] as [String: Any],
        ]
        let plan = try EntitlementsPolicy.plan(xml(bad.merging([Self.groups: ["group.a"]]) { $1 }))
        #expect(plan.dropped == bad.keys.sorted().map { .init(key: $0, reason: .unsupportedValue) })
        #expect(try kept(plan) == [Self.groups: ["group.a"]] as NSDictionary)
    }

    @Test func textTheSignerWouldAlterIsDropped() throws {
        let bad: [String: Any] = ["amp": "a&b", "tag": "</string><true/>", "newline": ["a\nb"], "key&": true, "": true, "inner": ["k<": true]]
        let plan = try EntitlementsPolicy.plan(xml(bad))
        #expect(plan.kept == nil)
        #expect(plan.dropped == bad.keys.sorted().map { .init(key: $0, reason: .unsupportedCharacters) })
    }

    /// The signer writes a longer key's length wrong, which breaks the DER copy without failing the export.
    @Test func aKeyOverTheSignersByteLimitIsDroppedAtAnyDepth() throws {
        let longest = String(repeating: "k", count: 127), tooLong = String(repeating: "k", count: 128)
        let multiByte = String(repeating: "é", count: 64)  // 64 characters, 128 bytes
        let good: [String: Any] = [longest: true, "nested": [longest: true]]
        #expect(try kept(EntitlementsPolicy.plan(xml(good))) == good as NSDictionary)

        for key in [tooLong, multiByte] {
            let bad: [String: Any] = [key: true, "inDictionary": [key: true], "inList": [["ok": [key: true]]]]
            let plan = try EntitlementsPolicy.plan(xml(bad.merging(good) { $1 }))
            #expect(plan.dropped == bad.keys.sorted().map { .init(key: $0, reason: .keyTooLong) })
            #expect(try kept(plan) == good as NSDictionary)
        }
    }

    @Test func deepNestingIsDropped() throws {
        let deep = (0..<100).reduce("x" as Any) { value, _ in [value] }
        let plan = try EntitlementsPolicy.plan(xml(["deep": deep]))
        #expect(plan == EntitlementsPlan(kept: nil, dropped: [.init(key: "deep", reason: .unsupportedValue)]))
    }

    @Test func anEmptyDictionaryKeepsNothing() throws {
        #expect(try EntitlementsPolicy.plan(xml([String: Any]())) == EntitlementsPlan(kept: nil, dropped: []))
    }

    @Test func anythingButAnXMLDictionaryFails() throws {
        #expect(throws: EntitlementsError.notADictionary) { try EntitlementsPolicy.plan(xml(["group.a"])) }
        #expect(throws: EntitlementsError.malformed) { try EntitlementsPolicy.plan(Data("<plist><dict><key>a</key></plist>".utf8)) }
        #expect(throws: EntitlementsError.malformed) { try EntitlementsPolicy.plan(Data()) }
        let binary = try PropertyListSerialization.data(fromPropertyList: ["a": true], format: .binary, options: 0)
        #expect(throws: EntitlementsError.malformed) { try EntitlementsPolicy.plan(binary) }
        #expect(throws: EntitlementsError.malformed) { try EntitlementsPolicy.plan(Data("{ a = b; }".utf8)) }
    }

    @Test func moreThanTheSignatureHasRoomForFails() throws {
        let many = ["groups": (0..<500).map { "group.example.\($0)" }]
        #expect(throws: EntitlementsError.tooLarge) { try EntitlementsPolicy.plan(xml(many)) }
    }
}
