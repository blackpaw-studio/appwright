import Testing
import Foundation
import AgentKit
@testable import EditRunKit

@Suite struct InputsDigestTests {
    private func file(_ name: String, _ text: String) -> BuildInputs.File { .init(name: name, load: { Data(text.utf8) }) }
    private func inputs(
        bundleID: String = "com.x.app", settings: BuildSettings = .default,
        sources: [BuildInputs.File] = [InputsDigestTests.f("A.swift", "a"), InputsDigestTests.f("B.swift", "b")],
        assets: [BuildInputs.File] = [InputsDigestTests.f("a/x.png", "px")],
        pins: [PackagesResolved.Pin] = [.init(url: "u1", tag: "1.0.0", commit: "c1")]
    ) -> BuildInputs { BuildInputs(bundleID: bundleID, settings: settings, sources: sources, assets: assets, pins: pins) }
    private static func f(_ name: String, _ text: String) -> BuildInputs.File { .init(name: name, load: { Data(text.utf8) }) }
    private func digest(_ i: BuildInputs) throws -> String { try InputsDigest.compute(i) }

    @Test func sameInputsMatch() throws {
        #expect(try digest(inputs()) == digest(inputs()))
    }

    @Test func eachInputChangesTheDigest() throws {
        let base = try digest(inputs())
        var variants: [BuildInputs] = [
            inputs(sources: [file("A.swift", "a2"), file("B.swift", "b")]),
            inputs(sources: [file("B.swift", "b"), file("A.swift", "a")]),
            inputs(assets: [file("a/x.png", "px2")]),
            inputs(assets: [file("b/x.png", "px")]),
            inputs(bundleID: "com.x.other"),
            inputs(pins: [.init(url: "u1", tag: "1.0.1", commit: "c1")]),
            inputs(pins: [.init(url: "u1", tag: "1.0.0", commit: "c2")]),
            inputs(pins: []),
        ]
        var s = BuildSettings.default; s.swiftMode = .six
        variants.append(inputs(settings: s))
        s = .default; s.strictConcurrency = .targeted
        variants.append(inputs(settings: s))
        s = .default; s.optimization = .release
        variants.append(inputs(settings: s))
        s = .default; s.customFlags = ["DEBUG_X"]
        variants.append(inputs(settings: s))
        s = .default; s.sdkVersion = "28.0"
        variants.append(inputs(settings: s))
        for (index, variant) in variants.enumerated() {
            #expect(try digest(variant) != base, "variant \(index) should change the digest")
        }
    }

    @Test func bytesMovingBetweenFieldsChangeTheDigest() throws {
        let a = try digest(inputs(sources: [file("A.swift", "bc")], assets: []))
        let b = try digest(inputs(sources: [file("A.swiftb", "c")], assets: []))
        let c = try digest(inputs(sources: [], assets: [file("A.swift", "bc")]))
        #expect(a != b)
        #expect(a != c)
    }

    @Test func assetAndPinOrderDoNotMatter() throws {
        let pins = [PackagesResolved.Pin(url: "u1", tag: "1", commit: "c"), .init(url: "u2", tag: "2", commit: nil)]
        let assets = [file("a.png", "1"), file("b.png", "2")]
        #expect(try digest(inputs(assets: assets, pins: pins)) == digest(inputs(assets: assets.reversed(), pins: pins.reversed())))
    }

    @Test func anUnreadableFileThrows() {
        struct Unreadable: Error {}
        let broken = BuildInputs.File(name: "A.swift", load: { throw Unreadable() })
        #expect(throws: Unreadable.self) { try InputsDigest.compute(inputs(sources: [broken])) }
        #expect(throws: Unreadable.self) { try InputsDigest.compute(inputs(assets: [broken])) }
    }
}
