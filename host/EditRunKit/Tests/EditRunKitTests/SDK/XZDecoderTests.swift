import Foundation
import Testing
@testable import EditRunKit

@Suite struct XZDecoderTests {
    private func decode(_ parts: [Data]) throws -> Data {
        let decoder = try XZDecoder()
        var out = Data()
        for part in parts {
            try part.withUnsafeBytes { try decoder.feed($0) { out.append(contentsOf: $0) } }
        }
        try decoder.finish { out.append(contentsOf: $0) }
        return out
    }

    private func firstXZChunk() throws -> (Data, Data) {
        let chunk = try #require(try SDKFixture.rawChunks().first { !$0.raw })
        return (SDKFixture.compressed(chunk, in: try SDKFixture.xip()), SDKFixture.expected(chunk, in: try SDKFixture.cpio()))
    }

    @Test func decodesFixtureChunkInPieces() throws {
        let (input, expected) = try firstXZChunk()
        #expect(try decode(pieces(input, sizes: [1, 7])) == expected)
    }

    @Test func decodesEveryFixtureChunkWhole() throws {
        let xip = try SDKFixture.xip(), cpio = try SDKFixture.cpio()
        for chunk in try SDKFixture.rawChunks() where !chunk.raw {
            #expect(try decode([SDKFixture.compressed(chunk, in: xip)]) == SDKFixture.expected(chunk, in: cpio), "chunk \(chunk.i)")
        }
    }

    @Test func rejectsCorruptStream() throws {
        var (input, _) = try firstXZChunk()
        input[input.count / 2] ^= 0xFF
        #expect(throws: XZDecoder.Failure.self) { try decode([input]) }
    }

    @Test func rejectsTruncatedStream() throws {
        let (input, _) = try firstXZChunk()
        #expect(throws: XZDecoder.Failure.truncated) { try decode([input.prefix(input.count - 9)]) }
    }

    @Test func rejectsTrailingBytes() throws {
        let (input, _) = try firstXZChunk()
        #expect(throws: XZDecoder.Failure.trailingData) { try decode([input + Data([0x42])]) }
    }
}
