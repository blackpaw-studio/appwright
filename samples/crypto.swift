// Slice-coverage sample for the C and Swift crypto/XML modules no other sample imports: CommonCrypto (a nested
// usr/include/CommonCrypto/module.modulemap), CryptoKit (a swiftinterface-only framework) and libxml2. Tracing it
// pulls their compile and link inputs into the slice, so `import CommonCrypto` works on device (issue #6).
// Compiled and linked, never run. No macros and no `@State` (SDK 27.2 makes it a macro).
import CommonCrypto
import CryptoKit
import Foundation
import libxml2
import SwiftUI

func commonCryptoSHA256(_ data: Data) -> [UInt8] {
    var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &digest) }
    return digest
}

func cryptoKitSHA256(_ data: Data) -> [UInt8] { Array(SHA256.hash(data: data)) }

func xmlParses(_ text: String) -> Bool {
    let bytes = Array(text.utf8CString)
    guard let doc = bytes.withUnsafeBufferPointer({ xmlParseMemory($0.baseAddress, Int32(bytes.count - 1)) }) else { return false }
    xmlFreeDoc(doc)
    return true
}

@main
struct CryptoApp: App {
    var body: some Scene {
        let data = Data("hello".utf8)
        let agree = commonCryptoSHA256(data) == cryptoKitSHA256(data)
        WindowGroup { Text("SHA-256 \(agree ? "agrees" : "differs"); xml \(xmlParses("<a/>") ? "ok" : "bad")") }
    }
}
