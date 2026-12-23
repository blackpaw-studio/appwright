import Testing
import Foundation
@testable import EditRunKit
import AgentKit

/// Where an import lets a stranger's text in, and the loops that text then goes through. Proof is by what is read and how often,
/// never by the clock.
@Suite struct ImportUntrustedTextTests {
    private static let marks = String(repeating: "\u{301}", count: UntrustedText.maxMarks + 1)
    private static let app = "@main struct A {}"

    // MARK: The boundary

    @Test func treePathsThatBreakTheRuleAreReportedAndNothingElse() throws {
        let tree = TreeFixture.tree(["A/App.swift": Self.app, "A/b\(Self.marks).swift": "", "A/Resources/c\(Self.marks).txt": ""])
        #expect(tree.files.map(\.path) == ["A/App.swift"])
        let mapping = try TreeFixture.map(tree)
        #expect(mapping.plan.sources.map(\.name) == ["App.swift"] && mapping.plan.assets.isEmpty)
        #expect(mapping.report.skips.sorted { $0.path.utf8.count < $1.path.utf8.count } == [.init(path: "A/b\(Self.marks).swift", reason: .invalidName),
                                              .init(path: "A/Resources/c\(Self.marks).txt", reason: .invalidName)])
    }

    /// A label is a name cut short, so different files can have the same one. Each is still a file left out.
    @Test func everyFileLeftOutIsReportedHoweverAlikeTheirLabels() throws {
        let start = String(repeating: "a", count: UntrustedText.maxReported)
        let names = ["b", "c", "d"].map { "A/\(start)\($0)\(Self.marks).txt" }
        for files in [["A.swift": Self.app], ["A.swift": Self.app, "project.json": #"{"formatVersion":2,"name":"S"}"#]] {
            var context = ImportContext(fallbackName: "x")
            context.unusablePaths = [names[0], names[1]].map(UntrustedText.forReport)
            let tree = TreeFixture.tree(files.merging([names[2]: ""]) { a, _ in a })
            let skips = try ImportMapper.map(tree, context: context).get().report.skips
            #expect(skips == Array(repeating: .init(path: UntrustedText.forReport(names[0]), reason: .invalidName), count: 3))
        }
    }

    /// Like one that can't be decoded: the files are imported as any repo's are.
    @Test func aProjectManifestThatBreaksTheRuleIsNotOne() throws {
        for field in [#""name":"a\#(Self.marks)""#, #""name":"A","x\#(Self.marks)":1"#, #""name":"A","fileOrder":["\#(Self.marks)"]"#] {
            let mapping = try TreeFixture.map(TreeFixture.tree(["A.swift": Self.app, "project.json": "{\"formatVersion\":2,\(field)}"]))
            #expect(mapping.plan.shape == .bestEffort)
        }
    }

    @Test func aManifestNameTooLongForOneIsReplaced() throws {
        let long = String(repeating: "a", count: UntrustedText.maxLength + 1)
        let json = #"{"formatVersion":2,"name":"\#(long)","displayName":"\#(long)"}"#
        let plan = try TreeFixture.map(TreeFixture.tree(["Top/A.swift": Self.app, "Top/project.json": json])).plan
        #expect(plan.shape == .shareSource && plan.name == "Top" && plan.displayName == "Top")
    }

    @Test func aPackageManifestOrPinsThatBreakTheRuleAreNotRead() throws {
        let hashes = String(repeating: "#", count: UntrustedText.maxHashes + 1)
        for source in ["// \(Self.marks)", "// \(hashes)"] {
            let mapping = try TreeFixture.map(TreeFixture.tree(["A.swift": Self.app, "Package.swift": source]))
            #expect(mapping.report.warnings == [.packageManifestUnreadable("its contents aren't valid")])
        }
        let pins = #"{"pins":[{"location":"https://github.com/a/b","state":{"version":"1.0.0"},"\#(Self.marks)":1}]}"#
        #expect(ImportPackagePlanner.pins(from: Data(pins.utf8)).isEmpty)
    }

    // MARK: Xcode projects

    private func settings(infoPlist: Any, targetName: Any = "App") -> XcodeTargetSettings? {
        let root: NSDictionary = ["rootObject": "P", "objects": [
            "P": ["targets": ["T"], "buildConfigurationList": "L"],
            "T": ["name": targetName, "productType": "com.apple.product-type.application", "buildConfigurationList": "L"],
            "L": ["buildConfigurations": ["C"]],
            "C": ["buildSettings": ["INFOPLIST_FILE": infoPlist, "CODE_SIGN_ENTITLEMENTS": "App.entitlements"]],
        ]]
        nonisolated(unsafe) let tree = root
        return UntrustedPlist.$parserForTests.withValue({ _ in tree }) { XcodeTargetSettings(pbxproj: Data(), projectName: "A") }
    }

    /// The value counts as absent, and its text is never bridged, hashed or searched.
    @Test func aProjectValueThatBreaksTheRuleIsAbsentAndUnread() throws {
        let long = try SpyString(String(repeating: "k", count: 1_025)), marked = try SpyString("a" + Self.marks)
        for value in [long, marked] {
            let app = try #require(settings(infoPlist: value.string)?.app)
            #expect(app.infoPlist == nil && app.entitlements == "App.entitlements")
        }
        #expect(long.touched.isEmpty)
        #expect(Set(marked.touched) == ["getCharacters"])
    }

    /// Each name keeps the rule; the path they are put together into doesn't.
    @Test func aPathIsCheckedAgainOnceItsVariablesAreFilledIn() throws {
        let half = String(repeating: "\u{301}", count: UntrustedText.maxMarks / 2 + 1)
        #expect(try #require(settings(infoPlist: "a$(TARGET_NAME)b$(TARGET_NAME)", targetName: half)?.app).infoPlist == "a\(half)b\(half)")
        #expect(try #require(settings(infoPlist: "a$(TARGET_NAME)$(TARGET_NAME)", targetName: half)?.app).infoPlist == nil)
        let long = String(repeating: "n", count: 250)
        #expect(try #require(settings(infoPlist: String(repeating: "$(TARGET_NAME)", count: 4), targetName: long)?.app).infoPlist?.count == 1_000)
        #expect(try #require(settings(infoPlist: String(repeating: "$(TARGET_NAME)", count: 5), targetName: long)?.app).infoPlist == nil)
    }

    @Test func variablesAreFilledInEitherSpelling() throws {
        let filled = PathVariables([("SRCROOT", "."), ("TARGET_NAME", "Ünï")])
        #expect(filled.fill("$(SRCROOT)/${TARGET_NAME}/$(TARGET_NAME).plist") == "./Ünï/Ünï.plist")
        for other in ["$(OTHER)/a", "$(SRCROOT}/a", "$SRCROOT/a", "a$", "$(", "$(SRCROOT", ""] { #expect(filled.fill(other) == other) }
        // A target can be named after its project.
        #expect(try #require(settings(infoPlist: "$(TARGET_NAME).plist", targetName: "$(PROJECT_NAME)-iOS")?.app).infoPlist == "A-iOS.plist")
    }

    @Test func aBadProjectValueLeavesTheFallbackToFindTheFile() throws {
        let project = """
        {objects = {P = {targets = (T, ); buildConfigurationList = L; };
        T = {name = "\(Self.marks)"; productType = "com.apple.product-type.application"; buildConfigurationList = L; };
        L = {buildConfigurations = (C, ); }; C = {buildSettings = {INFOPLIST_FILE = "Other/\(Self.marks).plist"; }; }; }; rootObject = P; }
        """
        let mapping = try TreeFixture.map(TreeFixture.tree([
            "A/App.swift": Self.app, "A/A.xcodeproj/project.pbxproj": project,
            "A/Info.plist": "<plist><dict><key>k</key><string>v</string></dict></plist>",
        ]))
        #expect(mapping.report.carried.map(\.source) == ["A/Info.plist"])
    }

    // MARK: Names

    /// The rule names were given by before: count from 2 until one is free.
    private func countingFromTwo(_ candidates: [String], taken: Set<String>, maxLength: Int) -> String {
        if let free = candidates.first(where: { $0.count <= maxLength && !taken.contains(ImportNames.collisionKey($0)) }) { return free }
        let base = candidates[candidates.count - 1]
        let ext = base.lastIndex(of: ".").map { String(base[$0...]) } ?? ""
        let stem = String(base.dropLast(ext.count))
        return (2...).lazy.map { n in String(stem.prefix(max(1, maxLength - "_\(n)\(ext)".count))) + "_\(n)\(ext)" }
            .first { !taken.contains(ImportNames.collisionKey($0)) }!
    }

    @Test(arguments: [Int.max, 9])
    func numberedNamesAreTheOnesCountingFromTwoGives(maxLength: Int) {
        // Every way to meet: case, a file already called `_2` or `_10`, stems cut to the same text, ß and SS, no extension.
        let stems = ["a", "A", "a_2", "a_1", "a_10", "long_name", "long_nama", "long_n_2", "ß", "SS", "é", "e\u{301}", "", "."]
        let bases = stems.flatMap { stem in [stem + ".png", stem + ".PNG", stem + ".js", stem] }.filter { !$0.isEmpty }
        var random = SplitMix(state: 7)
        var unique = UniqueNames(maxLength: maxLength), taken = Set<String>()
        for _ in 0..<1_500 {
            let candidates = (0...Int.random(in: 0...1, using: &random)).map { _ in bases.randomElement(using: &random)! }
            let name = unique.free(candidates)
            #expect(name == countingFromTwo(candidates, taken: taken, maxLength: maxLength))
            // A name that turns out not to be usable is not inserted, and has to be offered again.
            guard Int.random(in: 0..<10, using: &random) > 0 else { continue }
            unique.insert(name)
            taken.insert(ImportNames.collisionKey(name))
        }
    }

    /// One name, every spelling of one name, and names that are only the same once cut.
    @Test func eachTakenNameIsLookedAtOnce() {
        let count = 3_000
        let spelled = (0..<count).map { n in String((0..<12).map { bit in n >> bit & 1 == 0 ? "a" : "A" }) + ".txt" }
        let cut = (0..<count).map { String(repeating: "a", count: 56) + String(format: "%04d", $0 / 2) + ".txt" }
        for names in [Array(repeating: "a.txt", count: count), spelled, cut] {
            var unique = UniqueNames(maxLength: 64)
            for name in names { unique.insert(unique.free([name])) }
            #expect(unique.lookups < 6 * count)
        }
    }

    // MARK: Loops

    @Test func anAssetIsOnlyComparedWithItsNeighbours() {
        var accepted = AcceptedAssets()
        for n in 0..<2_000 { accepted.insert("F\(n % 40)/sub/f\(n).txt") }
        #expect(accepted.neighbours(of: "f1/SUB/other.txt").count == 2)
        #expect(accepted.neighbours(of: "new/f1.txt").isEmpty)
        #expect(accepted.neighbours(of: String(repeating: "a/", count: 500) + "a.txt").isEmpty)
    }

    /// The same answer as when all the accepted files are shown to the package's check.
    @Test func neighboursDecideAsAllTheFilesWould() {
        let parts = ["a", "A", "b", "a.txt", "A.txt", "b.txt", "x.bundle", "é"]
        var random = SplitMix(state: 11)
        var accepted = AcceptedAssets(), all: [String] = []
        for _ in 0..<2_000 {
            let path = (0...Int.random(in: 0...4, using: &random)).map { _ in parts.randomElement(using: &random)! }.joined(separator: "/")
            let expected: String? = if case .success(let valid) = AssetPath.validate(
                path, existingFiles: all, existingFolders: [], swiftFiles: ["a.swift"], executableName: nil), !valid.isOverwrite { valid.name } else { nil }
            #expect(accepted.validated(path) == expected)
            if let expected { accepted.insert(expected); all.append(expected) }
        }
        #expect(all.count > 10)
    }

    @Test func testFilesAreCheckedForClashesTogether() throws {
        let files = (0..<50).map { "Tests/T\($0).swift" } + ["Tests/app.swift"]
        let tree = TreeFixture.tree(Dictionary(uniqueKeysWithValues: files.map { ($0, "") }))
        var report = ImportReport(), calls = 0
        let accepted = ImportMapper.testFiles(files.map { (rest: $0, path: $0) }, sources: [.init(name: "App.swift", path: "App.swift")],
                                              tree: tree, report: &report) { calls += 1; return TestsRules.nameClashes(appFiles: $0, testFiles: $1) }
        #expect(calls == 1)
        #expect(accepted.count == 50)
        #expect(report.skips == [.init(path: "Tests/app.swift", reason: .invalidName)])
    }

    @Test func eachPackageAddressIsReadOnce() throws {
        let pins = (0..<100).map { #"{"location":"https://github.com/a/p\#($0)","state":{"version":"2.0.\#($0)"}}"# }
        let dependencies = (0..<100).reversed().map { #".package(url: "https://github.com/a/p\#($0).git", from: "1.0.0")"# }
        let manifest = "// swift-tools-version: 5.9\nimport PackageDescription\nlet package = Package(name: \"R\", dependencies: [\(dependencies.joined(separator: ","))], targets: [])"
        var calls = 0
        let outcome = ImportPackagePlanner.plan(TreeFixture.tree(["Package.swift": manifest, "Package.resolved": "{\"pins\":[\(pins.joined(separator: ","))]}"])) {
            calls += 1
            return try PackageURL.normalize($0)
        }
        #expect(calls == 200)
        #expect(outcome.requests.map(\.version) == (0..<100).reversed().map { "exact: 2.0.\($0)" })
    }

    @Test func pinsIgnoreFieldsOfTheWrongType() {
        func pins(_ json: String) -> [ImportPackagePlanner.Pin] { ImportPackagePlanner.pins(from: Data(json.utf8)) }
        #expect(pins(#"{"pins":[{"location":3,"repositoryURL":"r","state":{"version":null}},{"x":1},{"location":"l","state":"s"}],"version":"?"}"#)
                == [.init(location: "r", version: nil), .init(location: "l", version: nil)])
        #expect(pins(#"{"pins":[1],"object":{"pins":[{"repositoryURL":"r","state":{"version":"1.0.0"}}]}}"#) == [.init(location: "r", version: "1.0.0")])
        for broken in ["", "[]", "{}", #"{"pins":{}}"#, #"{"object":[]}"#] { #expect(pins(broken).isEmpty) }
    }

    @Test(arguments: [
        ("@main struct A {}", true), ("\t @main\nstruct A {}", true), ("import X\r\n@main", true), ("a\u{2028}@main{", true), ("@main", true),
        ("// @main", false), ("@mainActor", false), ("@main_", false), ("@main2", false), ("@main\u{301} x", false), ("x @main", false),
        ("@@main", false), ("@mai\n@mai", false), ("", false), (" \u{301}@main", false),
    ])
    func entryPointsAreFoundAtTheStartOfALine(source: String, expected: Bool) {
        #expect(EntryPointScanner.hasMainAttribute(source) == expected)
    }

    @Test(arguments: [
        ("import XCTest", true), ("  @testable import XCTest // x", true), ("import  XCTest.Y", false), ("import XCTestX", false),
        ("import XCTest\u{301}", false), ("// import XCTest", false), ("let a = 1\nimport XCTest", true), ("import", false),
    ])
    func xcTestImportsAreFoundByWholeWords(source: String, expected: Bool) {
        #expect(ImportMapper.isXCTestScaffolding(name: "A.swift", source) == expected)
    }
}

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
