import Foundation
import Testing
@testable import EditRunKit

private func manifest(_ body: String) throws -> PackageManifest {
    try PackageManifest.parse("// swift-tools-version:5.9\nimport PackageDescription\n\(body)")
}

private func validate(_ body: String, files: [String: String], products: [String]) throws -> ValidatedClosure {
    let tree = try makePackageTree(files)
    return try TargetValidator.validate(manifest: manifest(body), root: tree, products: products)
}

private func rejection(_ body: String, files: [String: String], products: [String], sourceLocation: SourceLocation = #_sourceLocation) -> TargetRejection? {
    do { _ = try validate(body, files: files, products: products); Issue.record("accepted", sourceLocation: sourceLocation); return nil }
    catch let error as TargetRejection { return error }
    catch { Issue.record("unexpected \(error)", sourceLocation: sourceLocation); return nil }
}

private let swiftFile = "public let x = 1\n"

@Suite struct TargetValidatorTests {
    @Test func acceptsAPureSwiftLibraryAndListsItsSources() throws {
        let closure = try validate(
            #"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K")])"#,
            files: ["Sources/K/B.swift": swiftFile, "Sources/K/A.swift": swiftFile, "Sources/K/sub/C.swift": swiftFile,
                    "Sources/K/K.docc/Intro.md": "doc"],
            products: ["K"])
        #expect(closure.targets.map(\.target.name) == ["K"])
        #expect(closure.targets[0].kind == .swift)
        #expect(closure.targets[0].sourceFiles.map(\.lastPathComponent) == ["A.swift", "B.swift", "C.swift"])
    }

    @Test func onlyTheClosureOfTheRequestedProductIsValidated() throws {
        // `Used` is fine; `Unused` has C code, an executable and a macro exist too: none of them is reachable.
        let closure = try validate("""
        let package = Package(name: "K", products: [.library(name: "Used", targets: ["Used"]), .library(name: "Unused", targets: ["Unused"])],
          targets: [.target(name: "Used", dependencies: ["Shared"]), .target(name: "Shared"), .target(name: "Unused", publicHeadersPath: "include"),
                    .executableTarget(name: "tool"), .macro(name: "M"), .testTarget(name: "KTests")])
        """, files: ["Sources/Used/U.swift": swiftFile, "Sources/Shared/S.swift": swiftFile, "Sources/Unused/u.c": "int x;"], products: ["Used"])
        #expect(closure.targets.map(\.target.name) == ["Shared", "Used"], "dependencies first")
    }

    @Test func aDependencyChainIsOrderedDependenciesFirst() throws {
        let closure = try validate("""
        let package = Package(name: "K", products: [.library(name: "A", targets: ["A"])],
          targets: [.target(name: "A", dependencies: ["B", .target(name: "C")]), .target(name: "B", dependencies: ["C"]), .target(name: "C")])
        """, files: ["Sources/A/a.swift": swiftFile, "Sources/B/b.swift": swiftFile, "Sources/C/c.swift": swiftFile], products: ["A"])
        #expect(closure.targets.map(\.target.name) == ["C", "B", "A"])
    }

    @Test func aCycleIsRejected() {
        let r = rejection("""
        let package = Package(name: "K", products: [.library(name: "A", targets: ["A"])],
          targets: [.target(name: "A", dependencies: ["B"]), .target(name: "B", dependencies: ["A"])])
        """, files: ["Sources/A/a.swift": swiftFile, "Sources/B/b.swift": swiftFile], products: ["A"])
        #expect(r?.reason.contains("cycle") == true)
    }

    @Test func externalProductsAreReportedForTheResolver() throws {
        let closure = try validate("""
        let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])],
          dependencies: [.package(url: "https://github.com/apple/swift-numerics.git", from: "1.0.0")],
          targets: [.target(name: "K", dependencies: [.product(name: "RealModule", package: "swift-numerics"), "Other"])])
        """, files: ["Sources/K/k.swift": swiftFile], products: ["K"])
        #expect(closure.external == [.init(product: "RealModule", package: "swift-numerics"), .init(product: "Other", package: nil)])
    }

    @Test func aByNameDependencyOnALocalTargetIsLocal() throws {
        let closure = try validate("""
        let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K", dependencies: ["Local"]), .target(name: "Local")])
        """, files: ["Sources/K/k.swift": swiftFile, "Sources/Local/l.swift": swiftFile], products: ["K"])
        #expect(closure.external.isEmpty)
        #expect(closure.targets.count == 2)
    }

    @Test func rejectsEachUnbuildableTargetKindWithItsName() {
        let cases: [(String, String)] = [
            (#".executableTarget(name: "T")"#, "executable"), (#".macro(name: "T")"#, "macro"),
            (#".plugin(name: "T", capability: .buildTool())"#, "plugin"), (#".binaryTarget(name: "T", path: "T.xcframework")"#, "binary"),
            (#".systemLibrary(name: "T")"#, "system"),
        ]
        for (target, word) in cases {
            let r = rejection("let package = Package(name: \"K\", products: [.library(name: \"T\", targets: [\"T\"])], targets: [\(target)])",
                              files: ["Sources/T/t.swift": swiftFile], products: ["T"])
            #expect(r?.target == "T")
            #expect(r?.reason.lowercased().contains(word) == true, "\(word): \(r?.reason ?? "")")
        }
    }

    @Test func rejectsResourcesExplicitAndImplicit() {
        let explicit = rejection(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K", resources: [.process("R")])])"#,
                                 files: ["Sources/K/k.swift": swiftFile], products: ["K"])
        #expect(explicit?.reason.contains("resources") == true)
        for file in ["Assets.xcassets/Contents.json", "Main.storyboard", "V.xib", "M.xcdatamodeld/x", "Shaders.metal"] {
            let implicit = rejection(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K")])"#,
                                     files: ["Sources/K/k.swift": swiftFile, "Sources/K/\(file)": "x"], products: ["K"])
            #expect(implicit?.reason.contains("resources") == true, "\(file)")
        }
    }

    @Test func anExcludedResourceFileIsFine() throws {
        _ = try validate(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K", exclude: ["Preview.xcassets"])])"#,
                         files: ["Sources/K/k.swift": swiftFile, "Sources/K/Preview.xcassets/Contents.json": "{}"], products: ["K"])
    }

    @Test func rejectsRealCAndObjectiveCAndCxx() {
        for file in ["x.c", "x.m", "x.mm", "x.cpp", "x.cc", "x.h"] {
            let r = rejection(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K")])"#,
                              files: ["Sources/K/k.swift": swiftFile, "Sources/K/\(file)": "int f(void) { return 1; }"], products: ["K"])
            #expect(r?.reason.contains("C, C++ or Objective-C") == true, "\(file)")
        }
        let include = rejection(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K")])"#,
                                files: ["Sources/K/k.swift": swiftFile, "Sources/K/include/k.h": "x"], products: ["K"])
        #expect(include?.reason.contains("C, C++ or Objective-C") == true)
    }

    @Test func aHeaderOnlyCShimIsAccepted() throws {
        let closure = try validate("""
        let package = Package(name: "N", products: [.library(name: "Real", targets: ["Real"])],
          targets: [.target(name: "Real", dependencies: ["_Shims"]), .target(name: "_Shims")])
        """, files: [
            "Sources/Real/r.swift": swiftFile,
            "Sources/_Shims/_Shims.c": "// only here to build the module\n/* block */\n#include \"_Shims.h\"\n",
            "Sources/_Shims/include/_Shims.h": "static inline int f(void) { return 1; }",
            "Sources/_Shims/include/module.modulemap": "module _Shims { header \"_Shims.h\" }",
        ], products: ["Real"])
        #expect(closure.targets.map(\.target.name) == ["_Shims", "Real"])
        let shim = closure.targets[0]
        #expect(shim.kind == .headerOnlyC)
        #expect(shim.headers == ["_Shims.h"])
        #expect(shim.includeDirectory?.lastPathComponent == "include")
    }

    @Test(arguments: ["../..", "..", ".", "a/b", "a\\b", "x\u{0}y", "x\ny"])
    func aTargetNameThatCouldLeaveTheSourceFolderIsRejected(name: String) throws {
        let literal = name.unicodeScalars.map { $0.value < 0x20 || $0 == "\\" || $0 == "\"" ? String(format: "\\u{%x}", $0.value) : String($0) }.joined()
        let manifestText = "let package = Package(name: \"K\", products: [.library(name: \"K\", targets: [\"\(literal)\"])], targets: [.target(name: \"\(literal)\")])"
        // A decoy that a traversing name would otherwise reach: `Sources/../..` is the package's parent.
        let tree = try makePackageTree(["Sources/K/k.swift": swiftFile])
        let outside = tree.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try "public let leaked = 1\n".write(to: outside.appendingPathComponent("leak.swift"), atomically: true, encoding: .utf8)
        do {
            let m = try manifest(manifestText)
            _ = try TargetValidator.validate(manifest: m, root: tree, products: ["K"])
            Issue.record("accepted \(name.debugDescription)")
        } catch is TargetRejection {
        } catch is PackageManifestError {
            // refusing at parse time is also a rejection
        }
    }

    @Test(arguments: [
        "include/a\" header \"/private/x.h",
        "include/a\nheader \"/private/x.h",
        "include/a\\b.h",
        "include/a b.h",
        "include/umbrella.h\" umbrella \"/etc",
    ])
    func aShimWithAHeaderNameThatCouldInjectIntoTheModuleMapIsRejected(header: String) throws {
        let tree = try makePackageTree(["Sources/S/s.c": "#include \"s.h\"\n"])
        let directory = tree.appendingPathComponent("Sources/S")
        let url = directory.appendingPathComponent(header)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "x".write(to: url, atomically: true, encoding: .utf8)
        let m = try manifest(#"let package = Package(name: "N", products: [.library(name: "S", targets: ["S"])], targets: [.target(name: "S")])"#)
        do {
            _ = try TargetValidator.validate(manifest: m, root: tree, products: ["S"])
            Issue.record("accepted \(header.debugDescription)")
        } catch is TargetRejection {}
    }

    @Test func headerPathsWithDotDotOrEmptyComponentsAreUnsafe() {
        for path in ["../x.h", "a/../x.h", "a//x.h", "/x.h", "./x.h", "", "a/"] { #expect(!TargetValidator.isSafeHeaderPath(path), "\(path)") }
        for path in ["x.h", "a/b.h", "a-b_c+d.v2.h"] { #expect(TargetValidator.isSafeHeaderPath(path), "\(path)") }
    }

    @Test func aShimWithNestedAndPunctuatedHeaderNamesIsStillAccepted() throws {
        let closure = try validate(#"let package = Package(name: "N", products: [.library(name: "S", targets: ["S"])], targets: [.target(name: "S")])"#,
                                   files: ["Sources/S/s.c": "#include \"s.h\"\n", "Sources/S/include/s.h": "x", "Sources/S/include/sub/a-b_c+d.v2.h": "y"],
                                   products: ["S"])
        #expect(closure.targets[0].headers == ["s.h", "sub/a-b_c+d.v2.h"])
    }

    @Test func aCShimWithRealCodeOrSettingsOrSwiftIsRejected() {
        let manifest = #"let package = Package(name: "N", products: [.library(name: "S", targets: ["S"])], targets: [.target(name: "S")])"#
        let withCode = rejection(manifest, files: ["Sources/S/s.c": "#include \"s.h\"\nint g(void) { return 2; }", "Sources/S/include/s.h": "int g(void);"], products: ["S"])
        #expect(withCode?.reason.contains("C, C++ or Objective-C") == true)
        let withSettings = rejection(#"let package = Package(name: "N", products: [.library(name: "S", targets: ["S"])], targets: [.target(name: "S", cSettings: [.define("X")])])"#,
                                     files: ["Sources/S/s.c": "#include \"s.h\"", "Sources/S/include/s.h": "x"], products: ["S"])
        #expect(withSettings?.reason.contains("C, C++ or Objective-C") == true)
        let mixed = rejection(manifest, files: ["Sources/S/s.c": "#include \"s.h\"", "Sources/S/include/s.h": "x", "Sources/S/s.swift": swiftFile], products: ["S"])
        #expect(mixed?.reason.contains("C, C++ or Objective-C") == true)
        let extraHeader = rejection(manifest, files: ["Sources/S/s.c": "#include \"s.h\"", "Sources/S/include/s.h": "x", "Sources/S/other.h": "y"], products: ["S"])
        #expect(extraHeader?.reason.contains("C, C++ or Objective-C") == true)
    }

    @Test func rejectsUnsafeFlagsAndInteropAndBuildToolPlugins() {
        let unsafe = rejection(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K", swiftSettings: [.unsafeFlags(["-O"])])])"#,
                               files: ["Sources/K/k.swift": swiftFile], products: ["K"])
        #expect(unsafe?.reason.contains("unsafeFlags") == true)
        let plugin = rejection(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K", plugins: [.plugin(name: "Gen")])])"#,
                               files: ["Sources/K/k.swift": swiftFile], products: ["K"])
        #expect(plugin?.reason.contains("plugin") == true)
    }

    @Test func aTargetWithNoSwiftFilesIsRejected() {
        let r = rejection(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K")])"#,
                          files: ["Sources/K/README.md": "x"], products: ["K"])
        #expect(r?.reason.contains("no Swift") == true)
    }

    @Test func customPathSourcesAndExcludeAreHonoured() throws {
        let closure = try validate(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K", path: "Lib/Core", exclude: ["Skip.swift", "gen"], sources: ["A.swift", "inner"])])"#,
                                   files: ["Lib/Core/A.swift": swiftFile, "Lib/Core/Skip.swift": swiftFile, "Lib/Core/B.swift": swiftFile,
                                           "Lib/Core/inner/C.swift": swiftFile, "Lib/Core/gen/D.swift": swiftFile], products: ["K"])
        #expect(closure.targets[0].sourceFiles.map(\.lastPathComponent) == ["A.swift", "C.swift"])
    }

    @Test func theConventionalSourceFolderNamesAreSearched() throws {
        for folder in ["Sources", "Source", "src", "srcs"] {
            let closure = try validate(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K")])"#,
                                       files: ["\(folder)/K/k.swift": swiftFile], products: ["K"])
            #expect(closure.targets[0].sourceFiles.count == 1, "\(folder)")
        }
    }

    @Test func asDeclaredPathCannotEscapeThePackage() {
        let r = rejection(#"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"])], targets: [.target(name: "K", path: "../outside")])"#,
                          files: ["Sources/K/k.swift": swiftFile], products: ["K"])
        #expect(r?.reason.contains("path") == true)
    }

    @Test func aRequestedProductThatIsNotALibraryOrIsMissingFails() {
        let m = #"let package = Package(name: "K", products: [.library(name: "K", targets: ["K"]), .executable(name: "tool", targets: ["K"])], targets: [.target(name: "K")])"#
        #expect(rejection(m, files: ["Sources/K/k.swift": swiftFile], products: ["Nope"])?.reason.contains("no library product") == true)
        #expect(rejection(m, files: ["Sources/K/k.swift": swiftFile], products: ["tool"])?.reason.contains("no library product") == true)
    }

    @Test func rejectionMessagesNameTheTarget() {
        let r = TargetRejection(target: "CKit", reason: "it has C code")
        #expect(r.message == "CKit can't be built: it has C code.")
    }
}
