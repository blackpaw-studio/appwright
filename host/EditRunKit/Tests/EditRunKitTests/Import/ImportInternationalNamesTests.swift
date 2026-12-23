import Testing
import Foundation
@testable import EditRunKit

/// Names in the scripts people write in go through a whole import, from the zip to the project, untouched by the limits on
/// untrusted text.
@Suite struct ImportInternationalNamesTests {
    /// Accents both composed and not, CJK, Thai with stacked marks, Hindi, vocalized Arabic, pointed Hebrew, Vietnamese,
    /// decomposed Korean and emoji joined into one.
    private static let names = [
        "Café", "Cafe\u{301}Bar", "写真ビューア", "사진", "\u{1112}\u{1161}\u{11AB}", "ที่นี่น้ำผึ้ง", "हिन्दी_क्षत्रिय", "مُحَمَّدٌ", "שָׁלוֹם", "Tiếng_Việt",
        "👩‍👩‍👧‍👦🏳️‍🌈",
    ]
    /// The file names a project gives them: as they are, but for the character that joins emoji, which file names can't have.
    private static let fileNames = names.dropLast().map { $0 + ".swift" } + ["👩_👩_👧_👦🏳️_🌈.swift"]

    private func mapped(_ zip: HostileZip) throws -> (mapping: ImportMapping, staged: [String]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ImportInternationalNamesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent("out")
        try ProjectZipExtractor.extract(zip: try zip.write(in: dir), to: out)
        let tree = try ImportTree.scan(directory: out)
        var context = ImportContext(fallbackName: "x")
        context.normalizeIcon = { $0 }
        return (try ImportMapper.map(tree, context: context).get(), tree.files.map(\.path))
    }

    @Test func anXcodeRepoKeepsEveryName() throws {
        let icon = try TreeFixture.image(1024, 1024)
        var zip = HostileZip()
        zip.file("プロジェクト/App.swift", "@main struct A {}")
        for name in Self.names {
            zip.file("プロジェクト/ソース/\(name).swift", "struct S {}")
            zip.file("プロジェクト/Resources/\(name).txt", "text")
        }
        zip.file("プロジェクト/設定/Thông_tin.plist", "<plist><dict><key>Clé_é</key><string>ที่นี่</string></dict></plist>")
        zip.add(.init(name: "プロジェクト/AppIcon.appiconset/アイコンé.png", data: Array(icon)))
        zip.file("プロジェクト/AppIcon.appiconset/Contents.json", #"{"images":[{"filename":"アイコン\u0065\u0301.png","idiom":"universal"}]}"#)
        zip.file("プロジェクト/アプリ.xcodeproj/project.pbxproj", """
        {objects = {
            P = {buildConfigurationList = L; targets = (T, ); };
            T = {name = "Thông_tin"; productType = "com.apple.product-type.application"; buildConfigurationList = L; };
            L = {buildConfigurations = (C, ); };
            C = {name = Release; buildSettings = {SDKROOT = iphoneos; INFOPLIST_FILE = "$(SRCROOT)/設定/$(TARGET_NAME).plist"; }; };
        }; rootObject = P; }
        """)
        let (mapping, paths) = try mapped(zip)

        #expect(paths.count == 1 + 2 * Self.names.count + 4)
        #expect(mapping.plan.name == "プロジェクト")
        #expect(Set(mapping.plan.sources.map(\.name)) == Set(["App.swift"] + Self.fileNames))
        // Asset names are ASCII, so these are renamed; each file still arrives.
        #expect(mapping.plan.assets.count == Self.names.count)
        #expect(mapping.report.renames.count == Self.names.count + 1)
        #expect(mapping.report.skips.isEmpty)
        #expect(mapping.report.carried.map(\.source).sorted() == ["プロジェクト/AppIcon.appiconset/アイコンé.png", "プロジェクト/設定/Thông_tin.plist"])
        let plist = try #require(mapping.plan.rootFiles[.infoPlist])
        #expect(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: String] == ["Clé_é": "ที่นี่"])
    }

    @Test(arguments: names)
    func aSharedProjectKeepsItsNameAndOrder(name: String) throws {
        let files = (["App"] + Self.names).reversed().map { $0 + ".swift" }
        let json = try JSONSerialization.data(withJSONObject: ["formatVersion": 2, "name": name, "displayName": name, "fileOrder": files] as [String: Any])
        var zip = HostileZip()
        zip.add(.init(name: "Top/project.json", data: Array(json)))
        for file in files { zip.file("Top/\(file)", file == "App.swift" ? "@main struct A {}" : "struct S {}") }
        let (mapping, _) = try mapped(zip)

        #expect(mapping.plan.shape == .shareSource)
        #expect(mapping.plan.name == name && mapping.plan.displayName == name)
        #expect(mapping.plan.sources.map(\.name) == Self.fileNames.reversed() + ["App.swift"])
        #expect(mapping.report.renames.map(\.to) == Self.fileNames.suffix(1) && mapping.report.skips.isEmpty)
    }
}
