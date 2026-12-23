import Foundation
import Testing
@testable import EditRunKit

/// The compiler-rt archive ships compressed (a raw `ar` archive in the IPA trips third-party signers) and is
/// extracted lazily to a writable folder before a link.
@Suite struct ClangRuntimeStoreTests {
    private let dir: TempDir
    private var bundled: URL { dir.url.appendingPathComponent("ResourceDir") }
    private var cache: URL { dir.url.appendingPathComponent("Caches") }
    private let name = "libclang_rt.ios.a"
    private static let archiveV1 = Data("!<arch>\nversion one".utf8) + Data(repeating: 7, count: 4096)
    private static let archiveV2 = Data("!<arch>\nversion two".utf8) + Data(repeating: 9, count: 4096)

    init() throws {
        dir = try TempDir("clangrt")
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
    }

    private var store: ClangRuntimeStore { ClangRuntimeStore(bundled: bundled, cache: cache) }

    private func ship(_ archive: Data) throws {
        let packed = try (archive as NSData).compressed(using: .lzfse) as Data
        try packed.write(to: bundled.appendingPathComponent("\(name).lzfse"))
    }

    @Test func extractsTheArchiveOnFirstUse() throws {
        try ship(Self.archiveV1)
        let url = try store.path(for: name)
        #expect(try Data(contentsOf: url) == Self.archiveV1)
        #expect(url.lastPathComponent == name)
        #expect(!url.path.hasPrefix(bundled.path))   // the bundle stays read-only
    }

    @Test func aCurrentCopyIsNotExtractedAgain() throws {
        try ship(Self.archiveV1)
        let first = try store.path(for: name)
        // Marker bytes after the real content would be wiped by a re-extract; a skip leaves the file untouched.
        let handle = try FileHandle(forWritingTo: first)
        try handle.seekToEnd(); try handle.write(contentsOf: Data([0xAB])); try handle.close()
        let second = try store.path(for: name)
        #expect(second == first)
        #expect(try Data(contentsOf: second) == Self.archiveV1 + Data([0xAB]))
    }

    @Test func aNewAppBuildReplacesTheStaleCopy() throws {
        try ship(Self.archiveV1)
        let old = try store.path(for: name)
        try ship(Self.archiveV2)
        let url = try store.path(for: name)
        #expect(try Data(contentsOf: url) == Self.archiveV2)
        #expect(!FileManager.default.fileExists(atPath: old.path))   // the stale copy is pruned
    }

    @Test func aTruncatedCopyIsReplaced() throws {
        try ship(Self.archiveV1)
        let url = try store.path(for: name)
        try Data().write(to: url)   // e.g. the cache was damaged outside our atomic write
        #expect(try Data(contentsOf: store.path(for: name)) == Self.archiveV1)
    }

    @Test func anInterruptedExtractLeavesNoUsableArchiveAndIsRecoveredFrom() throws {
        try ship(Self.archiveV1)
        let url = try store.path(for: name)
        try FileManager.default.removeItem(at: url)
        let leftover = url.deletingLastPathComponent().appendingPathComponent("\(name).tmp-crashed")
        try Data("!<arch>\npartial".utf8).write(to: leftover)
        let recovered = try store.path(for: name)
        #expect(try Data(contentsOf: recovered) == Self.archiveV1)
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
    }

    @Test func aMissingBundledArchiveThrowsAClearError() {
        #expect(throws: ClangRuntimeStore.Failure.missing(name)) { try store.path(for: name) }
    }

    @Test func aCorruptBundledArchiveThrowsAndWritesNothing() throws {
        try Data("not lzfse".utf8).write(to: bundled.appendingPathComponent("\(name).lzfse"))
        #expect(throws: ClangRuntimeStore.Failure.corrupt(name)) { try store.path(for: name) }
        let extracted = try? FileManager.default.subpathsOfDirectory(atPath: cache.path).filter { $0.hasSuffix(name) }
        #expect(extracted?.isEmpty ?? true)
    }

    @Test func aPayloadThatIsNotAnArchiveIsRejected() throws {
        try ship(Data("MZ definitely not ar".utf8))
        #expect(throws: ClangRuntimeStore.Failure.corrupt(name)) { try store.path(for: name) }
    }
}

/// A build-environment failure only tells the user to get the SDK when the SDK is what's missing.
@Suite struct BuildSetupMessageTests {
    private let sdkAdvice: LocalizedStringResource = "Get the iOS SDK."

    @Test func aMissingSDKGetsTheSDKAdvice() {
        #expect(BuildSetupMessage.message(for: SDKLocatorError.notInstalled("iphoneos"), sdkMissing: sdkAdvice).user == "Get the iOS SDK.")
    }

    @Test func aRuntimeFailureKeepsItsOwnMessage() {
        let text = BuildSetupMessage.message(for: ClangRuntimeStore.Failure.corrupt("libclang_rt.ios.a"), sdkMissing: sdkAdvice).user
        #expect(text.contains("libclang_rt.ios.a"))
        #expect(!text.contains("SDK"))
    }

    @Test func anUnwritableCacheTellsTheUserToFreeSpace() throws {
        let dir = try TempDir("clangrt-unwritable")
        let bundled = dir.url.appendingPathComponent("ResourceDir")
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        let packed = try (Data("!<arch>\nx".utf8) as NSData).compressed(using: .lzfse) as Data
        try packed.write(to: bundled.appendingPathComponent("libclang_rt.ios.a.lzfse"))
        let blocker = dir.url.appendingPathComponent("Caches")
        try Data().write(to: blocker)   // a file where the cache folder should be: every write under it fails
        let store = ClangRuntimeStore(bundled: bundled, cache: blocker)
        #expect(throws: ClangRuntimeStore.Failure.unwritable("libclang_rt.ios.a")) { try store.path(for: "libclang_rt.ios.a") }
        let text = BuildSetupMessage.message(for: ClangRuntimeStore.Failure.unwritable("libclang_rt.ios.a"), sdkMissing: sdkAdvice).user
        #expect(text.lowercased().contains("free up"))
    }
}
