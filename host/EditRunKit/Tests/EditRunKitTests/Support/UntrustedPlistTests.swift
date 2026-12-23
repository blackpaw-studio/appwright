import Testing
import Foundation
@testable import EditRunKit

/// The parsed tree, whose key the test keeps hold of.
private struct SpyTree: @unchecked Sendable {
    let key: SpyString
    let root: NSDictionary

    /// `depth` containers above the dictionary with the key, dictionaries and arrays in turn.
    init(keyLength: Int, depth: Int) throws {
        key = try SpyString(String(repeating: "k", count: keyLength))
        let inner = NSMutableDictionary()
        inner.setObject(true as NSNumber, forKey: key.string)
        let nested = (0..<depth).reduce(inner as Any) { value, level in level % 2 == 0 ? NSArray(array: [value]) : NSDictionary(object: value, forKey: "n" as NSString) }
        root = nested as? NSDictionary ?? NSDictionary(object: nested, forKey: "outer" as NSString)
        key.reset()  // building the dictionary hashed it
    }
}

/// Every look at it gives two more that were never seen before.
private final class EndlessArray: NSArray, @unchecked Sendable {
    override var count: Int { 2 }
    override func object(at index: Int) -> Any { EndlessArray() }
}

@Suite struct UntrustedPlistTests {
    private static let limit = UntrustedText.maxLength
    private static let xml = Data("<plist><dict/></plist>".utf8)

    /// Everything that parses a plist from outside, and whether it refused this one.
    enum Reader: CaseIterable, Sendable {
        case infoPlist, entitlements, importedInfoPlist, importedEntitlements, candidateInfoPlist, xcodeProject, guestBundle

        func refuses(_ data: Data) -> Bool {
            switch self {
            case .infoPlist: refusal { () throws(InfoPlistError) in _ = try InfoPlistMerge.parse(data) } == .unusableKey
            case .entitlements: refusal { () throws(EntitlementsError) in _ = try EntitlementsPolicy.plan(data) } == .unusableKey
            case .importedInfoPlist: ImportPlistFilter.filter(data, as: .infoPlist) == .unusable(.invalidContents)
            case .importedEntitlements: ImportPlistFilter.filter(data, as: .entitlements) == .unusable(.invalidContents)
            case .candidateInfoPlist: ImportPlistFilter.dictionary(data) == nil
            case .xcodeProject: XcodeTargetSettings(pbxproj: data, projectName: "A") == nil
            case .guestBundle: UntrustedPlist.dictionary(data) == nil
            }
        }

        private func refusal<E: Error>(_ body: () throws(E) -> Void) -> E? {
            do { try body(); return nil } catch { return error }
        }
    }

    /// The proof is what the reader did to the key, not how long it took: with only its length read, no text can have been
    /// bridged, hashed, normalized or compared.
    @Test(arguments: Reader.allCases, [0, 1, 2, 7])
    func anOverlongKeyIsRefusedOnItsLengthAlone(reader: Reader, depth: Int) throws {
        let tree = try SpyTree(keyLength: Self.limit + 1, depth: depth)
        let isRefused = UntrustedPlist.$parserForTests.withValue({ _ in tree.root }) { reader.refuses(Self.xml) }
        #expect(isRefused)
        #expect(tree.key.touched.isEmpty)
        #expect(tree.key.measured > 0)
    }

    /// Without this, a spy that saw nothing would prove nothing.
    @Test func theSpySeesASwiftDictionaryBeingMade() throws {
        let tree = try SpyTree(keyLength: Self.limit, depth: 0)
        let root = try UntrustedPlist.$parserForTests.withValue({ _ in tree.root }) { try UntrustedPlist.read(Self.xml).root }
        // A key within the limit has its units copied, which normalizes nothing.
        #expect(Set(tree.key.touched) == ["getCharacters"])
        tree.key.reset()
        #expect((root as? [String: Any])?.count == 1)
        #expect(!tree.key.touched.isEmpty)
    }

    /// Foundation's real parser, with the marks that make Swift's normalization quadratic. A reader that
    /// touched the key would also take seconds.
    @Test(arguments: Reader.allCases, [false, true])
    func aRealFileWithAHugeKeyIsRefused(reader: Reader, isNested: Bool) {
        let entry = "<key>a\(String(repeating: "\u{301}\u{323}", count: 15_000))</key><true/>"
        let body = isNested ? "<key>x</key><array><dict>\(entry)</dict></array>" : entry
        #expect(reader.refuses(Data("<plist><dict>\(body)</dict></plist>".utf8)))
    }

    /// Many such keys are as slow as one long one. U+1D167 is a mark outside the basic plane.
    @Test(arguments: ["\u{301}\u{323}", "\u{1D167}\u{1D167}"])
    func aLongRunOfMarksIsRefusedHoweverShortTheKey(pair: String) {
        let most = "a" + String(repeating: pair, count: UntrustedText.maxMarks / 2)
        func file(_ key: String) -> Data { Data("<plist><dict><key>x</key><dict><key>\(key)</key><true/></dict></dict></plist>".utf8) }
        #expect(UntrustedPlist.dictionary(file(most + "b" + pair)) != nil)
        #expect(UntrustedPlist.dictionary(file(most + pair)) == nil)
    }

    /// UTF-16 units, so a character outside the basic plane counts twice.
    @Test func theLimitIsInclusive() {
        func reads(_ key: String) -> Bool { UntrustedPlist.dictionary(Data("<plist><dict><key>\(key)</key><true/></dict></plist>".utf8)) != nil }
        #expect(reads(String(repeating: "k", count: Self.limit)))
        #expect(!reads(String(repeating: "k", count: Self.limit + 1)))
        #expect(reads(String(repeating: "😀", count: Self.limit / 2)))
        #expect(!reads(String(repeating: "😀", count: Self.limit / 2 + 1)))
    }

    // MARK: Shared containers

    /// A binary file can refer to one container any number of times. Proof is by how many are visited, never by the clock.
    @Test(arguments: BinaryPlist.Kind.allCases)
    func aContainerReferredToManyTimesIsVisitedOnce(kind: BinaryPlist.Kind) throws {
        let depth = 16
        var visits = 0
        let read = try UntrustedPlist.read(BinaryPlist.sharedTree(kind, depth: depth)) { visits += 1 }
        #expect(read.format == .binary)
        #expect(visits == depth + 1)
    }

    /// Should Foundation ever hand out a copy for each reference, nothing shows that two are one. A file holds no more
    /// containers than it has bytes, so the walk stops there.
    @Test func aTreeWithMoreContainersThanItsFileCouldHoldIsRefused() {
        nonisolated(unsafe) let tree = EndlessArray()
        var visits = 0
        #expect(throws: UntrustedPlist.TooManyContainers.self) {
            try UntrustedPlist.$parserForTests.withValue({ _ in tree }) { try UntrustedPlist.read(Self.xml) { visits += 1 } }
        }
        #expect(visits <= UntrustedPlist.minContainerLimit)
    }

    /// Foundation's own parser takes exponential time over some binary files, so a reader of XML mustn't hand it one.
    @Test(arguments: [Reader.infoPlist, .entitlements, .importedInfoPlist, .importedEntitlements, .candidateInfoPlist, .xcodeProject])
    func aReaderOfXMLRefusesABinaryFileBeforeItIsParsed(reader: Reader) throws {
        let binary = BinaryPlist.sharedTree(.dictionaries, depth: 2)
        nonisolated(unsafe) var parsed = 0
        let root = NSDictionary()
        nonisolated(unsafe) let tree = root
        UntrustedPlist.$parserForTests.withValue({ _ in parsed += 1; return tree }) {
            switch reader {
            case .infoPlist: #expect(throws: InfoPlistError.notXML) { try InfoPlistMerge.parse(binary) }
            case .entitlements: #expect(throws: EntitlementsError.malformed) { try EntitlementsPolicy.plan(binary) }
            default: #expect(reader.refuses(binary))
            }
        }
        #expect(parsed == 0)
    }

    @Test func theRefusalSaysWhy() {
        for text in [InfoPlistError.unusableKey.diagnostic(for: .model).message, EntitlementsError.unusableKey.localizedDescription] {
            #expect(text.contains("longer than 512 characters or has too many combining marks"))
        }
    }
}
