import Testing
import Foundation
import UniformTypeIdentifiers
import AgentKit
@testable import EditRunKit

/// What a best-effort import makes of an Xcode repo's Info.plist, entitlements and app icon.
@Suite struct ImportMapperRootFilesTests {
    private let app = Data("@main struct A {}".utf8)

    private func map(_ files: [String: Data], normalizeIcon: (@Sendable (Data) throws -> Data)? = nil) throws -> ImportMapping {
        var all = files
        all["MyApp/App.swift"] = app
        var context = ImportContext(name: "MyApp", fallbackName: "x")
        // Copying unless a test says otherwise: these are about which image is chosen, not what normalizing does to it.
        context.normalizeIcon = normalizeIcon ?? { $0 }
        return try ImportMapper.map(.memory(all), context: context).get()
    }

    private func plist(_ body: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>\(body)</dict></plist>
        """.utf8)
    }

    private func named(_ name: String) -> Data { plist("<key>CFBundleDisplayName</key><string>\(name)</string>") }

    private func dictionary(_ data: Data?) throws -> NSDictionary {
        let data = try #require(data)
        #expect(String(decoding: data.prefix(5), as: UTF8.self) == "<?xml")
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary)
    }

    private func chosenPlist(_ mapping: ImportMapping) -> String? {
        mapping.report.carried.first { $0.file == .infoPlist }?.source
    }

    /// An extension target listed first, then the app target whose plist has an unusual name.
    private func pbxproj(appPlist: String, extensionPlist: String = "Share/Info.plist") -> Data {
        Data("""
        // !$*UTF8*$!
        {
            archiveVersion = 1;
            objects = {
                P /* Project object */ = {isa = PBXProject; buildConfigurationList = PL; projectDirPath = ""; targets = (EXT, APP, ); };
                EXT = {isa = PBXNativeTarget; name = Share; productType = "com.apple.product-type.app-extension"; buildConfigurationList = EL; };
                APP = {isa = PBXNativeTarget; name = MyApp; productType = "com.apple.product-type.application"; buildConfigurationList = AL; };
                PL = {isa = XCConfigurationList; buildConfigurations = (PR, ); defaultConfigurationName = Release; };
                EL = {isa = XCConfigurationList; buildConfigurations = (ER, ); defaultConfigurationName = Release; };
                AL = {isa = XCConfigurationList; buildConfigurations = (AD, AR, ); defaultConfigurationName = Release; };
                PR = {isa = XCBuildConfiguration; name = Release; buildSettings = {SDKROOT = iphoneos; }; };
                ER = {isa = XCBuildConfiguration; name = Release; buildSettings = {INFOPLIST_FILE = "\(extensionPlist)"; }; };
                AD = {isa = XCBuildConfiguration; name = Debug; buildSettings = {INFOPLIST_FILE = "Debug.plist"; }; };
                AR = {isa = XCBuildConfiguration; name = Release; buildSettings = {INFOPLIST_FILE = "\(appPlist)"; }; };
            };
            rootObject = P /* Project object */;
        }
        """.utf8)
    }

    // MARK: Which Info.plist

    @Test(arguments: ["Config/Supporting/MyApp-Info.plist", "$(SRCROOT)/Config/Supporting/MyApp-Info.plist",
                      "./Config/Supporting/$(TARGET_NAME)-Info.plist"])
    func theApplicationTargetsPlistWinsOverAShallowerOne(setting: String) throws {
        let mapping = try map([
            "MyApp.xcodeproj/project.pbxproj": pbxproj(appPlist: setting),
            "Config/Supporting/MyApp-Info.plist": named("App"),
            "Share/Info.plist": named("Share"),
            "Debug.plist": named("Debug"),
            "Info.plist": named("Stray"),
        ])
        #expect(chosenPlist(mapping) == "Config/Supporting/MyApp-Info.plist")
        #expect(try dictionary(mapping.plan.rootFiles[.infoPlist]) == ["CFBundleDisplayName": "App"])
    }

    @Test func theProjectFolderIsTheBaseForItsPaths() throws {
        let mapping = try map(["Apps/iOS/MyApp.xcodeproj/project.pbxproj": pbxproj(appPlist: "../Shared/App.plist"),
                               "Apps/Shared/App.plist": named("Shared")])
        #expect(chosenPlist(mapping) == "Apps/Shared/App.plist")
    }

    @Test(arguments: ["../../etc/Info.plist", "/etc/Info.plist", "$(CUSTOM_DIR)/Info.plist", "Missing/Info.plist", ""])
    func aPlistPathThatIsNotAFileInTheTreeFallsBackToTheShallowestPlist(setting: String) throws {
        let mapping = try map(["MyApp.xcodeproj/project.pbxproj": pbxproj(appPlist: setting),
                               "MyApp/Info.plist": named("Fallback"), "Share/Info.plist": named("Share")])
        #expect(chosenPlist(mapping) == "MyApp/Info.plist")
    }

    @Test(arguments: ["", "{", "(((((", "{objects = 3; rootObject = P; }", "{objects = {P = {targets = (P, Q, ); }; }; rootObject = P; }",
                      "{ a = \(String(repeating: "(", count: 100_000))", "bplist00garbage",
                      "<?xml version=\"1.0\"?><plist version=\"1.0\"><array/></plist>"])
    func anOddProjectFileFallsBackWithoutFailing(contents: String) throws {
        let mapping = try map(["MyApp.xcodeproj/project.pbxproj": Data(contents.utf8), "MyApp/Info.plist": named("Fallback")])
        #expect(chosenPlist(mapping) == "MyApp/Info.plist")
    }

    @Test func theFallbackPassesOverTestExtensionAndDependencyPlists() throws {
        let mapping = try map([
            "Pods/P/Info.plist": named("Pod"),
            "MyAppTests/Info.plist": named("Tests"),
            "Kit.framework/Info.plist": named("Framework"),
            "MyApp Watch App/Info.plist": named("Watch"),
            "ShareExtension/Info.plist": named("Folder says extension"),
            "Aaa/Info.plist": plist("<key>NSExtension</key><dict/>"),
            "Sources/MyApp/Supporting/Info.plist": named("Deep"),
        ])
        #expect(chosenPlist(mapping) == "Sources/MyApp/Supporting/Info.plist")
    }

    // MARK: What is left out

    @Test func protectedKeysBuildSettingReferencesAndStoryboardsAreDroppedAndReported() throws {
        let mapping = try map(["MyApp/Info.plist": plist("""
        <key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
        <key>CFBundleExecutable</key><string>x</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
        <key>MinimumOSVersion</key><string>15.0</string>
        <key>CFBundleVersion</key><string>7</string>
        <key>CFBundleIcons</key><dict/>
        <key>CFBundleIcons~ipad</key><dict/>
        <key>CFBundleIconFiles</key><array/>
        <key>CFBundleName</key><string>${PRODUCT_NAME}</string>
        <key>UIMainStoryboardFile</key><string>Main</string>
        <key>CFBundleShortVersionString</key><string>2.5</string>
        <key>CFBundleURLTypes</key><array><dict>
            <key>CFBundleURLName</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
            <key>CFBundleURLSchemes</key><array><string>myapp</string><string>app-$(CONFIGURATION)</string></array>
        </dict></array>
        <key>Onlyrefs</key><dict><key>a</key><string>$(A)</string></dict>
        <key>Empty</key><array/>
        <key>UIRequiresFullScreen</key><true/>
        """)])
        #expect(try dictionary(mapping.plan.rootFiles[.infoPlist]) == [
            "CFBundleShortVersionString": "2.5", "CFBundleURLTypes": [["CFBundleURLSchemes": ["myapp"]]], "Empty": [String](),
            "UIRequiresFullScreen": true,
        ] as NSDictionary)
        let dropped = mapping.report.droppedKeys
        #expect(dropped.allSatisfy { $0.file == .infoPlist })
        let protected = ["CFBundleExecutable", "CFBundleIconFiles", "CFBundleIcons", "CFBundleIcons~ipad", "CFBundleIdentifier",
                         "CFBundlePackageType", "CFBundleSupportedPlatforms", "CFBundleVersion", "MinimumOSVersion"]
        #expect(dropped.filter { $0.reason == .setByAppwright }.map(\.key) == protected)
        #expect(dropped.filter { $0.reason == .buildSetting }.map(\.key) == [
            "CFBundleName", "CFBundleURLTypes[0].CFBundleURLName", "CFBundleURLTypes[0].CFBundleURLSchemes[1]", "Onlyrefs.a",
        ])
        #expect(dropped.filter { $0.reason == .storyboard }.map(\.key) == ["UIMainStoryboardFile"])
        #expect(mapping.report.skips.isEmpty && mapping.report.skippedByKind.isEmpty)
        #expect(!mapping.report.isClean)
        #expect(mapping.report.plainText.contains("MyApp/Info.plist"))
        #expect(mapping.report.plainText.contains("CFBundleURLTypes[0].CFBundleURLName"))
    }

    @Test func aPlistWithNothingLeftIsNotBroughtInButItsKeysAreReported() throws {
        let mapping = try map(["MyApp/Info.plist": plist("<key>CFBundleIdentifier</key><string>a.b</string>")])
        #expect(mapping.plan.rootFiles.isEmpty && mapping.report.carried.isEmpty)
        #expect(mapping.report.droppedKeys == [.init(file: .infoPlist, key: "CFBundleIdentifier", reason: .setByAppwright)])
        #expect(mapping.report.skippedByKind.isEmpty)
    }

    static let unusablePlists: [Data] = [
        Data(), Data("<plist><dict>".utf8), Data("{ a = b; }".utf8), Data("bplist00\u{1}\u{2}".utf8), Data([0xFF, 0xFE, 0x00]),
        Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><array/></plist>".utf8),
        Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>a</key>\(String(repeating: "<array>", count: 100))\(String(repeating: "</array>", count: 100))</dict></plist>".utf8),
        Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>a</key>\(String(repeating: "<array>", count: 5_000))".utf8),
    ]

    @Test(arguments: unusablePlists)
    func anUnusablePlistIsReportedAndTheImportStillSucceeds(data: Data) throws {
        let mapping = try map(["MyApp/Info.plist": data, "MyApp/MyApp.entitlements": data])
        #expect(mapping.plan.rootFiles.isEmpty && mapping.report.carried.isEmpty)
        #expect(mapping.report.skips == [.init(path: "MyApp/Info.plist", reason: .invalidContents),
                                         .init(path: "MyApp/MyApp.entitlements", reason: .invalidContents)])
    }

    @Test func oversizedFilesAreNotReadAsPlists() throws {
        let mapping = try map(["MyApp/Info.plist": Data(count: ProjectRootFile.infoPlist.maxBytes + 1),
                               "MyApp/MyApp.entitlements": Data(count: ProjectRootFile.entitlements.maxBytes + 1)])
        #expect(mapping.report.skips == [
            .init(path: "MyApp/Info.plist", reason: .tooLarge(limit: ProjectRootFile.infoPlist.maxBytes)),
            .init(path: "MyApp/MyApp.entitlements", reason: .tooLarge(limit: ProjectRootFile.entitlements.maxBytes)),
        ])
    }

    // MARK: Entitlements

    @Test func theFirstEntitlementsFileInPathOrderIsBroughtInWithoutReferences() throws {
        let mapping = try map([
            "Pods/A.entitlements": named("pod"),
            "Alpha/Alpha.entitlements": plist("""
            <key>com.apple.security.application-groups</key><array><string>group.a</string></array>
            <key>keychain-access-groups</key><array><string>$(AppIdentifierPrefix)a</string></array>
            """),
            "Beta/Beta.entitlements": named("beta"),
        ])
        #expect(try dictionary(mapping.plan.rootFiles[.entitlements]) == ["com.apple.security.application-groups": ["group.a"]] as NSDictionary)
        #expect(mapping.report.carried == [.init(file: .entitlements, source: "Alpha/Alpha.entitlements")])
        #expect(mapping.report.droppedKeys == [.init(file: .entitlements, key: "keychain-access-groups[0]", reason: .buildSetting)])
        // The other one is still left out, and counted; the pod's never was one.
        #expect(mapping.report.skippedByKind == [.entitlements: 1])
    }

    // MARK: Icon

    private func image(_ width: Int, _ height: Int, type: UTType = .png) throws -> Data {
        try TreeFixture.image(width, height, type: type)
    }

    private let set = "MyApp/Assets.xcassets/AppIcon.appiconset"

    @Test func theLargestImageInTheIconSetWins() throws {
        let large = try image(64, 64)
        let mapping = try map([
            "MyApp/Assets.xcassets/Contents.json": Data("{}".utf8),
            "\(set)/Contents.json": Data("{}".utf8),
            "\(set)/a-small.png": try image(32, 32),
            "\(set)/b-large.png": large,
        ])
        #expect(mapping.plan.rootFiles[.appIcon] == large)
        #expect(mapping.report.carried == [.init(file: .appIcon, source: "\(set)/b-large.png")])
        #expect(mapping.plan.assets.isEmpty)
        // Nothing but the icon was in the catalog.
        #expect(mapping.report.skippedByKind.isEmpty && mapping.report.skips.isEmpty)
    }

    @Test func aCatalogWithMoreThanTheIconIsStillCounted() throws {
        let mapping = try map(["\(set)/icon.png": try image(64, 64),
                               "MyApp/Assets.xcassets/Accent.colorset/Contents.json": Data("{}".utf8)])
        #expect(mapping.report.skippedByKind == [.assetCatalog: 1])
    }

    @Test func darkTintedMacAndWatchImagesLoseToTheDefaultIOSOne() throws {
        let light = try image(64, 64)
        let contents = """
        {"images": [
          {"filename": "a-dark.png", "idiom": "universal", "platform": "ios", "appearances": [{"appearance": "luminosity", "value": "dark"}]},
          {"filename": "b-mac.png", "idiom": "mac"},
          {"filename": "c-watch.png", "idiom": "universal", "platform": "watchos"},
          {"filename": "d-light.png", "idiom": "universal", "platform": "ios"},
          {"filename": "../../../outside.png", "idiom": "universal"},
          {"filename": "missing.png"}, {}
        ]}
        """
        let mapping = try map([
            "\(set)/Contents.json": Data(contents.utf8),
            "\(set)/a-dark.png": try image(64, 64, type: .jpeg), "\(set)/b-mac.png": try image(128, 128),
            "\(set)/c-watch.png": try image(128, 128), "\(set)/d-light.png": light,
        ])
        #expect(mapping.plan.rootFiles[.appIcon] == light)
    }

    @Test func aRootAppIconBecomesTheIconAndNotAnAsset() throws {
        let root = try image(32, 32)
        let mapping = try map(["AppIcon.png": root, "\(set)/icon.png": try image(64, 64), "Resources/AppIcon.png": try image(16, 16)])
        #expect(mapping.plan.rootFiles[.appIcon] == root)
        #expect(mapping.plan.assets.map(\.path) == ["Resources/AppIcon.png"])
        #expect(mapping.report.skips.isEmpty)
    }

    @Test(arguments: [Data(), Data("not an image".utf8), Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])])
    func anImageThatCannotBeReadIsReported(data: Data) throws {
        let mapping = try map(["\(set)/icon.png": data])
        #expect(mapping.plan.rootFiles.isEmpty)
        #expect(mapping.report.skips == [.init(path: "\(set)/icon.png", reason: .invalidContents)])
    }

    @Test func theIconGoesThroughTheNormalizerAndASmallOneIsNoted() throws {
        let normalized = try image(1024, 1024)
        let mapping = try map(["\(set)/icon.png": try image(64, 64)], normalizeIcon: { _ in normalized })
        #expect(mapping.plan.rootFiles[.appIcon] == normalized)
        #expect(mapping.report.warnings.contains(.iconEnlarged))

        let large = try map(["\(set)/icon.png": try image(1100, 1100)], normalizeIcon: { _ in normalized })
        #expect(!large.report.warnings.contains(.iconEnlarged))
        // Copied as it is, a small icon stays small, so nothing claims otherwise.
        #expect(!(try map(["\(set)/icon.png": try image(64, 64)])).report.warnings.contains(.iconEnlarged))
    }

    @Test func anIconTheNormalizerRefusesIsReported() throws {
        struct Refused: Error {}
        let mapping = try map(["\(set)/icon.png": try image(64, 64)], normalizeIcon: { _ in throw Refused() })
        #expect(mapping.plan.rootFiles.isEmpty && mapping.report.carried.isEmpty)
        #expect(mapping.report.skips == [.init(path: "\(set)/icon.png", reason: .invalidContents)])
    }
}
