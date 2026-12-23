import Foundation

/// Writes a binary property list by hand: Foundation's writer never refers to one container twice.
enum BinaryPlist {
    enum Kind: CaseIterable, Sendable { case arrays, dictionaries }

    /// A tree `depth` containers deep, each referring twice to the next, so a walk that follows every reference visits
    /// 2^(depth+1) - 1 containers. The innermost one is empty.
    static func sharedTree(_ kind: Kind, depth: Int) -> Data {
        let keyA = UInt8(depth + 1), keyB = UInt8(depth + 2)
        let levels: [[UInt8]] = (0..<depth).map { level in
            let next = UInt8(level + 1)
            return kind == .arrays ? [0xA2, next, next] : [0xD2, keyA, keyB, next, next]
        }
        let innermost: [UInt8] = kind == .arrays ? [0xA0] : [0xD0]
        return file(levels + [innermost, [0x51, UInt8(ascii: "a")], [0x51, UInt8(ascii: "b")]])
    }

    /// The first object is the top one. References are one byte, offsets two.
    private static func file(_ objects: [[UInt8]]) -> Data {
        var bytes = Array("bplist00".utf8)
        let offsets = objects.map { object in
            defer { bytes += object }
            return bytes.count
        }
        let table = bytes.count
        for offset in offsets { bytes += [UInt8(offset >> 8), UInt8(offset & 0xFF)] }
        bytes += [0, 0, 0, 0, 0, 0, 2, 1]
        for value in [objects.count, 0, table] { withUnsafeBytes(of: UInt64(value).bigEndian) { bytes += $0 } }
        return Data(bytes)
    }
}
