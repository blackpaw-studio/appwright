import Testing
import Foundation
@testable import EditRunKit

private struct NoBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

private func makeExecutor() throws -> (ProjectToolExecutor, ProjectAssetStore) {
    let (store, project, assets) = try makeAssetStore()
    return (ProjectToolExecutor(store: store, projectID: project.id, builder: NoBuilder(), isKnownSymbol: { _ in true }), assets)
}

@Suite struct ProjectToolExecutorAssetTests {
    @Test func textAndBase64WritesProduceIdenticalBytes() async throws {
        let (exec, assets) = try makeExecutor()
        let text = "héllo\n"
        let a = await exec.run(.writeAsset(name: "a.txt", contents: text, encoding: .text))
        let b = await exec.run(.writeAsset(name: "b.txt", contents: Data(text.utf8).base64EncodedString(), encoding: .base64))
        #expect(!a.isError && !b.isError)
        #expect(try assets.read(name: "a.txt", limit: 100) == (try assets.read(name: "b.txt", limit: 100)))
        #expect(a.effect == .wroteAsset(name: "a.txt", bytes: 7, change: LineChange(added: 1, removed: 0, hunk: [.added("héllo")])))
        guard case .wroteAsset(_, _, let binaryChange) = b.effect else { Issue.record("no write effect"); return }
        #expect(binaryChange == nil, "base64 writes carry no line counts")
        #expect(a.text == "Wrote a.txt (7 B).")
    }

    @Test func theOldTextIsDiffedInFullEvenWhenItIsLargerThanAReadTruncates() async throws {
        let (exec, assets) = try makeExecutor()
        let old = (1...20_000).map { "line \($0)" }.joined(separator: "\n")
        #expect(old.utf8.count > AssetLimits.textReadBytes)
        try assets.write(name: "big.txt", data: Data(old.utf8))
        let new = old.replacingOccurrences(of: "line 19999", with: "changed")
        let out = await exec.run(.writeAsset(name: "big.txt", contents: new, encoding: .text))
        guard case .wroteAsset(_, _, let change?) = out.effect else { Issue.record("no counts: \(out)"); return }
        #expect(change.added == 1 && change.removed == 1)
    }

    @Test func aMultiByteCharacterSplitByTheReadLimitDoesNotCountEverythingAsAdded() async throws {
        let (exec, assets) = try makeExecutor()
        // 3-byte characters, so the 64 KiB read limit falls inside one.
        let wide = String(repeating: "€", count: 30_000)
        #expect(AssetLimits.textReadBytes % 3 != 0)
        try assets.write(name: "wide.txt", data: Data((wide + "\ntail one\n").utf8))
        let out = await exec.run(.writeAsset(name: "wide.txt", contents: wide + "\ntail two\n", encoding: .text))
        guard case .wroteAsset(_, _, let change?) = out.effect else { Issue.record("no counts: \(out)"); return }
        #expect(change.added == 1 && change.removed == 1)
    }

    @Test func overOneMebibyteIsRejectedAndLeavesNoFile() async throws {
        let (exec, assets) = try makeExecutor()
        let out = await exec.run(.writeAsset(name: "big.txt", contents: String(repeating: "a", count: 1_048_577), encoding: .text))
        #expect(out.isError)
        #expect(out.text.contains("1 MB"))
        #expect(assets.list().isEmpty)
        let exact = await exec.run(.writeAsset(name: "ok.txt", contents: String(repeating: "a", count: 1_048_576), encoding: .text))
        #expect(!exact.isError)
    }

    @Test func badBase64IsRejected() async throws {
        let (exec, assets) = try makeExecutor()
        let out = await exec.run(.writeAsset(name: "a.png", contents: "not base64!!", encoding: .base64))
        #expect(out.isError)
        #expect(out.text.contains("base64"))
        #expect(assets.list().isEmpty)
    }

    @Test func anOverwriteReplacesContentAndKeepsTheExistingSpelling() async throws {
        let (exec, assets) = try makeExecutor()
        _ = await exec.run(.writeAsset(name: "Data.json", contents: "[1]", encoding: .text))
        let out = await exec.run(.writeAsset(name: "data.JSON", contents: "[1,2]", encoding: .text))
        #expect(!out.isError)
        #expect(assets.list() == [ProjectAsset(name: "Data.json", bytes: 5, kind: .text)])
    }

    @Test func theProjectTotalCapExcludesTheBytesBeingReplaced() async throws {
        let (exec, assets) = try makeExecutor()
        for i in 0..<49 { try assets.write(name: "f\(i).bin.txt", data: Data(count: 1_048_576)) }
        try assets.write(name: "last.txt", data: Data(count: 1_048_576 - 10))
        // 49 MiB + (1 MiB - 10) in the project; adding 1 MiB would pass 50 MiB, replacing last.txt would not.
        let add = await exec.run(.writeAsset(name: "new.txt", contents: String(repeating: "a", count: 1_048_576), encoding: .text))
        #expect(add.isError && add.text.contains("50 MB"))
        let replace = await exec.run(.writeAsset(name: "last.txt", contents: String(repeating: "a", count: 1_048_576), encoding: .text))
        #expect(!replace.isError)
    }

    @Test func listFilesShowsBothSections() async throws {
        let (exec, _) = try makeExecutor()
        let empty = await exec.run(.listFiles)
        #expect(empty.text.contains("App.swift") && empty.text.contains("(no assets)"))
        _ = await exec.run(.writeAsset(name: "data.json", contents: String(repeating: "a", count: 4096), encoding: .text))
        let out = await exec.run(.listFiles)
        #expect(out.text.contains("App.swift"))
        #expect(out.text.contains("Assets:\n- data.json (4 KB)"))
    }

    @Test func readFileTruncatesALargeTextAssetWithANote() async throws {
        let (exec, assets) = try makeExecutor()
        try assets.write(name: "big.csv", data: Data(repeating: UInt8(ascii: "a"), count: 70 * 1024))
        let out = await exec.run(.readFile(name: "big.csv"))
        #expect(!out.isError)
        #expect(out.text.hasSuffix("[Truncated: showing 64 KB of 70 KB]"))
        #expect(out.text.hasPrefix(String(repeating: "a", count: 64 * 1024)))
    }

    @Test func truncationNeverSplitsAMultibyteCharacter() async throws {
        let (exec, assets) = try makeExecutor()
        // 64 KiB boundary falls inside a 2-byte "é".
        let data = Data(repeating: UInt8(ascii: "a"), count: 64 * 1024 - 1) + Data("éé".utf8)
        try assets.write(name: "u.txt", data: data)
        let out = await exec.run(.readFile(name: "u.txt"))
        #expect(!out.isError)
    }

    @Test func readFileOnASmallTextAssetReturnsItWithoutANote() async throws {
        let (exec, _) = try makeExecutor()
        _ = await exec.run(.writeAsset(name: "d.json", contents: "{\"a\":1}", encoding: .text))
        let out = await exec.run(.readFile(name: "d.json"))
        #expect(out.text == "{\"a\":1}")
    }

    @Test func readFileOnABinaryAssetIsAnErrorNamingKindAndSize() async throws {
        let (exec, assets) = try makeExecutor()
        try assets.write(name: "p.png", data: Data(count: 2048))
        let out = await exec.run(.readFile(name: "p.png"))
        #expect(out.isError)
        #expect(out.text.contains("image") && out.text.contains("2 KB"))
    }

    @Test func readFileOnInvalidUTF8TextIsAnError() async throws {
        let (exec, assets) = try makeExecutor()
        try assets.write(name: "bad.txt", data: Data([0xFF, 0xFE, 0x00]))
        #expect(await exec.run(.readFile(name: "bad.txt")).isError)
    }

    @Test func deleteFileRemovesAnAsset() async throws {
        let (exec, assets) = try makeExecutor()
        try assets.write(name: "a.txt", data: Data("x".utf8))
        let out = await exec.run(.deleteFile(name: "a.txt"))
        #expect(!out.isError)
        #expect(out.effect == .deletedAsset(name: "a.txt"))
        #expect(assets.list().isEmpty)
    }

    @Test func deleteFileOfAnUnknownNameStillExplains() async throws {
        let (exec, _) = try makeExecutor()
        let out = await exec.run(.deleteFile(name: "nope.png"))
        #expect(out.isError && out.text.contains("nope.png"))
    }

    @Test func writeFileStillRejectsNonSwiftNames() async throws {
        let (exec, _) = try makeExecutor()
        let out = await exec.run(.writeFile(name: "x.json", contents: "{}"))
        #expect(out.isError)
    }
}
