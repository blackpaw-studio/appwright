import Testing
import Foundation
@testable import EditRunKit

@Suite struct InfoPlistKeyLinesTests {
    private func lines(_ text: String) -> [String: Int] { InfoPlistKeyLines.scan(Data(text.utf8)).lines }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func everyKindOfLineEndingCountsOnce(ending: String) {
        let text = ["<?xml version=\"1.0\"?>", "<plist>", "<dict>", "", "<key>A</key>", "<string>é", "</string>", "<key>B</key><true/>", "</dict></plist>"]
        #expect(lines(text.joined(separator: ending)) == ["A": 5, "B": 8])
    }

    @Test func onlyTheTopLevelDictionarysOwnKeysCount() {
        #expect(lines("""
            <plist><dict>
            <key>A</key><dict><key>Inner</key><array><dict><key>Deep</key><true/></dict></array></dict>
            <!-- <key>Comment</key> <dict> -->
            <key>B</key><string><![CDATA[<key>Text</key><dict>]]></string>
            <key>C</key><dict/>
            <key>D</key ><array />
            <key>A</key><true/>
            </dict></plist>
            <dict><key>After</key><true/></dict>
            """) == ["A": 7, "B": 4, "C": 5, "D": 6])
    }

    @Test func whatComesBeforeTheRootIsSkipped() {
        #expect(lines("""
            <?xml version="1.0"?>
            <?note <dict><key>X</key> <!-- ?>
            <!DOCTYPE plist [
              <!ENTITY a "]> <dict><key>X</key>">
              <!-- ]> <dict><key>X</key> -->
              <?note ]> <dict><key>X</key> ?>
            ]>
            <plist><dict>
            <key>A</key><true/>
            </dict></plist>
            """) == ["A": 9])
    }

    @Test func aCommentNeedsItsOwnClosingDashes() {
        #expect(lines("<plist><dict>\n<!--> <key>A</key> -->\n<key>B</key><true/></dict></plist>") == ["B": 3])
    }

    /// Hashing it is what must not happen.
    @Test func anOverlongKeyIsSkipped() {
        let long = "a" + String(repeating: "\u{301}\u{323}", count: 50_000)
        #expect(lines("<plist><dict>\n<key>\(long)</key><true/>\n<key>B</key><true/></dict></plist>") == ["B": 3])
        let longest = String(repeating: "語", count: UntrustedPlist.maxKeyLength)
        #expect(lines("<plist><dict><key>\(longest)</key><true/></dict></plist>") == [longest: 1])
    }

    /// An imported project's plist is scanned while the build holds the compiler. Reads are counted instead of time, so
    /// this says the same on any machine; starting over at each token would take thousands of times the file's size.
    @Test(arguments: [
        ("<?x ", "<!--", "?><plist><dict/></plist>"),
        ("<?x ", "<!--", ""),
        ("", "<!--", ""),
        ("<plist><dict>", "<key", ""),
        ("<plist><dict>", "<key>", ""),
        ("<plist><dict>", "<key", "></key></dict></plist>"),
        ("<plist><dict><key>A</key><string>", "<![CDATA[", ""),
        ("<?x ", "<![CDATA[", "?><plist><dict/></plist>"),
        ("", "<!DOCTYPE", ""),
        ("", "<!DOCTYPE[", ""),
        ("<!DOCTYPE plist [", "<!--", ""),
        ("<!DOCTYPE plist [", "\"'", ""),
        ("<plist>", "<?", ""),
        ("<plist>", "<", ""),
        ("<plist>", "</", ""),
        ("<plist><dict>", "<key>a</key>", ""),
    ])
    func hostileInputIsReadInTimeProportionalToItsSize(start: String, repeated: String, end: String) {
        let size = ProjectRootFile.infoPlist.maxBytes
        let count = (size - start.utf8.count - end.utf8.count) / repeated.utf8.count
        let data = Data((start + String(repeating: repeated, count: count) + end).utf8)
        #expect(InfoPlistKeyLines.scan(data).reads < 20 * size)
    }
}
