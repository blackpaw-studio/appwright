import Testing
import Foundation
import AgentKit
@testable import EditRunKit

/// The package-build seam hands package modules to `BuildArgs.module` unchanged.
@Suite struct BuildArgsPackagesTests {
    static let env = BuildEnvironment(
        triple: "arm64-apple-ios\(testMinOS)", sdk: "/sdk", resourceDir: "/res", moduleCachePath: "/cache",
        pluginServerPath: "/fw/p.dylib", pluginPath: "/fw", linkPlatform: "2", minOS: testMinOS, sdkVersion: "18.0",
        clangRuntime: "/res/clang_rt.a", compilerID: "swiftlang-test")

    @Test func thePackageEnvironmentCarriesTheCompileTargetAndCacheKeyInputs() {
        let package = Self.env.packageBuild
        #expect([package.triple, package.sdk, package.resourceDir, package.moduleCachePath, package.compilerID, package.sdkVersion]
            == ["arm64-apple-ios\(testMinOS)", "/sdk", "/res", "/cache", "swiftlang-test", "18.0"])
    }

    @Test func aPackageModuleCompilesWithBuildArgsModule() throws {
        let compile = PackageModuleCompile(sources: [URL(fileURLWithPath: "/p/T.swift")], moduleName: "TallyKit", swiftVersion: 5,
                                           settings: ["-DFANCY"], importPaths: ["/deps/Core"], objectOut: "/o/T.o", moduleOut: "/o/T.swiftmodule")
        let args = try Self.env.packageModuleArguments(compile)
        #expect(args == (try BuildArgs.module(sources: compile.sources, moduleName: "TallyKit", swiftVersion: 5, settings: ["-DFANCY"],
                                              importPaths: ["/deps/Core"], env: Self.env, objectOut: "/o/T.o", moduleOut: "/o/T.swiftmodule")))
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { args[$0 + 1] } }
        #expect(value("-emit-module-path") == "/o/T.swiftmodule")
        #expect(args.suffix(2) == ["-o", "/o/T.o"])
        #expect(value("-swift-version") == "5")
    }
}
