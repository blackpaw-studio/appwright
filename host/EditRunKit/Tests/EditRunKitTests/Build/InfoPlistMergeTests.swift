import Testing
import Foundation
@testable import AgentKit
@testable import EditRunKit

/// Project files can come from strangers, so besides the merge itself these cover plists no editor would write.
@Suite struct InfoPlistMergeTests {
    private let generated: [String: Any] = [
        "CFBundleIdentifier": "studio.blackpaw.guest.timer", "CFBundleExecutable": "Timer", "CFBundlePackageType": "APPL",
        "CFBundleSupportedPlatforms": ["iPhoneOS"], "MinimumOSVersion": testMinOS, "CFBundleVersion": "7",
        "CFBundleDisplayName": "Timer #7", "CFBundleShortVersionString": "1.0", "UIDeviceFamily": [1, 2],
    ]

    /// The body starts on line 4, as in a file Xcode writes.
    private func xml(_ body: String) -> Data {
        Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            \(body)
            </plist>
            """.utf8)
    }

    private func merged(_ body: String) throws -> [String: Any] {
        InfoPlistMerge.merge(generated: generated, project: try InfoPlistMerge.parse(xml(body)))
    }

    private func failure(_ data: Data) -> InfoPlistError? {
        do { _ = try InfoPlistMerge.parse(data); return nil } catch { return error }
    }

    // MARK: Merge

    @Test func aProjectKeyWinsAndNewKeysAreAdded() throws {
        let plist = try merged("""
            <dict>
            <key>CFBundleDisplayName</key><string>Egg Timer</string>
            <key>CFBundleShortVersionString</key><string>2.3</string>
            <key>UIDeviceFamily</key><array><integer>1</integer></array>
            <key>ExampleGreeting</key><string>hello</string>
            </dict>
            """)
        #expect(plist["CFBundleDisplayName"] as? String == "Egg Timer")
        #expect(plist["CFBundleShortVersionString"] as? String == "2.3")
        #expect(plist["UIDeviceFamily"] as? [Int] == [1])
        #expect(plist["ExampleGreeting"] as? String == "hello")
        #expect(plist["CFBundleIdentifier"] as? String == "studio.blackpaw.guest.timer")
    }

    @Test func noProjectPlistLeavesTheGeneratedOneAlone() {
        #expect(NSDictionary(dictionary: InfoPlistMerge.merge(generated: generated, project: nil)).isEqual(to: generated))
    }

    /// ExternalAccessory reads the protocols from `Bundle.main`, so an app for an accessory needs them in Run as well.
    @Test func externalAccessoryProtocolsPassThrough() throws {
        let plist = try merged("""
            <dict><key>UISupportedExternalAccessoryProtocols</key><array><string>com.example.accessory</string></array></dict>
            """)
        #expect(plist["UISupportedExternalAccessoryProtocols"] as? [String] == ["com.example.accessory"])
    }

    // MARK: Protected keys

    @Test(arguments: [
        ("CFBundleIdentifier", "<string>com.example.other</string>"),
        ("CFBundleExecutable", "<string>Other</string>"),
        ("CFBundlePackageType", "<string>BNDL</string>"),
        ("CFBundleSupportedPlatforms", "<array><string>MacOSX</string></array>"),
        ("MinimumOSVersion", "<string>12.0</string>"),
        ("CFBundleVersion", "<string>999</string>"),
        ("CFBundleIcons", "<dict/>"),
        ("CFBundleIcons~ipad", "<dict/>"),
        ("CFBundleIconFiles", "<array><string>x.png</string></array>"),
        ("LCBundleIdentifier", "<string>com.example.other</string>"),
        ("LCBundleExecutable", "<string>Other</string>"),
        ("LCPatchRevision", "<integer>7</integer>"),
    ])
    func aProtectedKeyKeepsAppwrightsValueWithOneWarning(key: String, value: String) throws {
        let project = try InfoPlistMerge.parse(xml("<dict>\n<key>Kept</key><true/>\n<key>\(key)</key>\(value)\n</dict>"))
        let plist = InfoPlistMerge.merge(generated: generated, project: project)
        #expect((plist[key] as? NSObject) == (generated[key] as? NSObject))
        #expect(plist["Kept"] as? Bool == true)
        #expect(project.warnings == [InfoPlistWarning(key: key, line: 6)])
    }

    /// iOS reads `Key~iphone` and `Key-iphoneos` in place of `Key`, so they would get past the list.
    @Test(arguments: ["~iphone", "-iphoneos", "-iphoneos~ipad"])
    func aDeviceVariantOfAProtectedKeyIsProtectedToo(suffix: String) throws {
        let project = try InfoPlistMerge.parse(xml("<dict><key>CFBundleExecutable\(suffix)</key><string>x</string></dict>"))
        #expect(project.values.isEmpty)
        #expect(project.warnings == [InfoPlistWarning(key: "CFBundleExecutable", line: 4)])
    }

    @Test func anyNumberOfVariantsGivesOneWarning() throws {
        let keys = (1...500).map { "<key>CFBundleVersion~\($0)</key><string>x</string>" }.joined(separator: "\n")
        #expect(try InfoPlistMerge.parse(xml("<dict>\n\(keys)\n</dict>")).warnings == [InfoPlistWarning(key: "CFBundleVersion", line: 5)])
    }

    @Test func keysThatOnlyResembleProtectedOnesAreTheProjects() throws {
        let project = try InfoPlistMerge.parse(xml("<dict><key>LCAnything</key><string>a</string><key>CFBundleVersionNote</key><string>b</string></dict>"))
        #expect(project.warnings.isEmpty)
        #expect(Set(project.values.keys) == ["LCAnything", "CFBundleVersionNote"])
    }

    @Test(arguments: [
        ("CFBundleVersion", "<integer>3</integer>", InfoPlistValueType.string),
        ("CFBundleSupportedPlatforms", "<string>iPhoneOS</string>", .strings),
        ("CFBundleIconFiles", "<array><integer>1</integer></array>", .strings),
        ("CFBundleIcons~ipad", "<string>x</string>", .dictionary),
        ("LCPatchRevision", "<string>7</string>", .number),
    ])
    func aProtectedKeyWithTheWrongTypeFailsWithItsLine(key: String, value: String, expected: InfoPlistValueType) {
        let data = xml("<dict>\n<!-- <key>\(key)</key> -->\n<key>\(key)</key>\n\(value)\n"
            + "<!-- <key>\(key)</key> -->\n<key>Outer</key><dict><key>\(key)</key><true/></dict>\n</dict>")
        #expect(failure(data) == .wrongType(key: key, expected: expected, line: 6), "the nested and commented-out keys aren't it")
    }

    /// Import filters with the same rule.
    @Test func isProtectedCoversVariantsAndTheRuntimesKeys() {
        for key in ["CFBundleIdentifier", "CFBundleIcons~ipad", "CFBundleExecutable~iphone", "CFBundleVersion-iphoneos~ipad",
                    "LCBundleIdentifier", "LCBundleExecutable", "LCPatchRevision"] {
            #expect(InfoPlistMerge.isProtected(key), "\(key)")
        }
        for key in ["CFBundleDisplayName", "CFBundleVersionNote", "UISupportedInterfaceOrientations~ipad", "LCAnything", "~ipad", ""] {
            #expect(!InfoPlistMerge.isProtected(key), "\(key)")
        }
    }

    // MARK: Files that aren't a usable plist

    @Test func malformedXMLFailsWithTheParsersLine() throws {
        let error = try #require(failure(xml("<dict>\n<key>A</key>\n<string>b</strin>\n</dict>")))
        guard case .malformed(let line, let reason) = error else { Issue.record("\(error)"); return }
        #expect(line == 6)
        #expect(!reason.isEmpty)
        #expect(error.diagnostic(for: .user).line == 6)
    }

    /// The parser quotes the file's text in its error, and that ends up on screen and in the model's context.
    @Test func aLongParserErrorIsCutShort() throws {
        let error = try #require(failure(xml("<dict><key>A</key><\(String(repeating: "x", count: 50_000))/></dict>")))
        #expect(error.diagnostic(for: .model).message.count < 500)
    }

    @Test func aParserErrorMadeOfOneEndlessCharacterIsCutShortToo() throws {
        let marks = "e" + String(repeating: "\u{301}", count: 50_000)
        let error = try #require(failure(xml("<dict><key>A</key><\(marks)/></dict>")))
        #expect(error.diagnostic(for: .model).message.utf8.count < 1_000)
    }

    @Test func aNonDictionaryRootFails() {
        #expect(failure(xml("<array/>")) == .notADictionary)
    }

    @Test func binaryAndOldStylePlistsAreRefused() throws {
        let binary = try PropertyListSerialization.data(fromPropertyList: ["A": "b"], format: .binary, options: 0)
        #expect(failure(binary) == .notXML)
        #expect(failure(Data("{ A = b; }".utf8)) == .notXML)
        #expect(failure(Data("hello".utf8)) == .notXML)
    }

    @Test func anEmptyFileFails() {
        guard case .malformed = failure(Data()) else { Issue.record("an empty file parsed"); return }
    }

    /// Deep nesting costs a recursion per level, and indenting it multiplies the size of what's written.
    @Test(arguments: [40, 400, 15_000])
    func absurdNestingIsAnErrorNotACrash(depth: Int) {
        let nested = String(repeating: "<array>", count: depth) + String(repeating: "</array>", count: depth)
        #expect(failure(xml("<dict><key>A</key>\(nested)</dict>")) != nil)
    }

    /// Everything that reads the finished bundle gives up at `GuestInstaller.maxPlistBytes`.
    @Test func aPlistThatGrowsPastWhatTheRuntimeReadsIsRefused() {
        let escaped = String(repeating: ">", count: 250_000)  // written back as "&gt;"
        #expect(failure(xml("<dict><key>A</key><string>\(escaped)</string></dict>")) == .tooLarge)
    }

    @Test(arguments: ["<date>2026-01-01T00:00:00Z</date>", "<data>AAEC</data>", "<real>nan</real>", "<integer>-9223372036854775808</integer>",
                      "<dict><key>CF$UID</key><integer>3</integer></dict>", "<string><![CDATA[<dict>&]]></string>"])
    func everyValueTypeSurvivesBeingWrittenAgain(value: String) throws {
        let plist = try merged("<dict><key>Odd</key>\(value)</dict>")
        let written = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let read = try #require(PropertyListSerialization.propertyList(from: written, format: nil) as? [String: Any])
        #expect(read["Odd"] != nil)
    }

    // MARK: Wording

    @Test func diagnosticsNameTheFileAndLineForBothReaders() throws {
        let warning = try #require(try InfoPlistMerge.parse(xml("<dict>\n<key>CFBundleVersion</key><string>1</string></dict>")).warnings.first)
        let translated = TextAudience.$userTransform.withValue({ "[t] " + $0 }) { warning.diagnostic(for: .user) }
        let english = TextAudience.$userTransform.withValue({ "[t] " + $0 }) { warning.diagnostic(for: .model) }
        #expect(translated.message.hasPrefix("[t] "))
        #expect(!english.message.hasPrefix("[t] "))
        for diagnostic in [translated, english] {
            #expect(diagnostic.file == "Info.plist")
            #expect(diagnostic.line == 5)
            #expect(diagnostic.severity == .warning)
            #expect(diagnostic.message.contains("CFBundleVersion"))
        }
        #expect(InfoPlistError.notADictionary.diagnostic(for: .model).severity == .error)
    }

    @Test func aFileThatCantBeReadIsADiagnosticInEnglishForTheModel() {
        let error = ProjectRootFileError.link(.infoPlist)
        let message = TextAudience.$userTransform.withValue({ _ in "übersetzt" }) { InfoPlistError.unreadable(error).diagnostic(for: .model).message }
        #expect(message.contains("Info.plist is a link"))
    }
}
