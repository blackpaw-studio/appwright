import Foundation

/// The one way to parse a property list that someone else may have written: an imported repo's, a project's, a guest's.
///
/// Foundation's parser takes any key. Swift doesn't: hashing or comparing a `String` normalizes it first, and a long run of
/// combining marks makes that quadratic, so one 256 KB key holds a build up for minutes. A dictionary cast to `[String: Any]`
/// hashes all its keys, so they are measured here first, while they are still `NSString`s.
enum UntrustedPlist {
    /// A key that breaks the rule in `UntrustedText`, at any depth.
    struct UnusableKey: Error, Equatable {}
    /// Following the references gave more containers than the file could hold.
    struct TooManyContainers: Error, Equatable {}
    /// A tree is let through with this many containers however short its file.
    static let minContainerLimit = 1 << 16

    /// Whether `data` is in the binary format, which Foundation knows by its first bytes. A binary file can refer to one
    /// container any number of times: writing its tree out repeats it each time, and Foundation's own parser takes
    /// exponential time over some sets. So whoever only takes XML asks this before parsing.
    static func isBinary(_ data: Data) -> Bool { data.starts(with: Data("bplist".utf8)) }

    /// Tests only: stands in for Foundation's parser, to hand back a tree that records what is done to it.
    @TaskLocal static var parserForTests: (@Sendable (Data) -> Any)?

    /// The root value with every key in it checked. Throws `UnusableKey`, `TooManyContainers`, or Foundation's own error for
    /// what doesn't parse. `onVisit` is told of each container looked into.
    static func read(_ data: Data, onVisit: () -> Void = {}) throws -> (root: Any, format: PropertyListSerialization.PropertyListFormat) {
        var format = PropertyListSerialization.PropertyListFormat.xml
        let root = try parserForTests?(data) ?? PropertyListSerialization.propertyList(from: data, format: &format)
        // Every container takes at least a byte of the file.
        guard try hasOnlyUsableKeys(root, limit: max(data.count, minContainerLimit), onVisit: onVisit) else { throw UnusableKey() }
        return (root, format)
    }

    /// `root` when it is a dictionary, whatever the format.
    static func dictionary(_ data: Data) -> [String: Any]? {
        (try? read(data))?.root as? [String: Any]
    }

    /// Enumerating hands out the `NSString` itself. Pending containers are a list, not recursion: the nesting is the file's.
    /// Each container is looked into once, however often it is referred to: Foundation hands out the same object for every
    /// reference. Those looked into are kept, so that no other can take an identity of theirs.
    private static func hasOnlyUsableKeys(_ root: Any, limit: Int, onVisit: () -> Void) throws(TooManyContainers) -> Bool {
        var pending = [root]
        var visited: [ObjectIdentifier: AnyObject] = [:]
        while let next = pending.popLast() {
            guard next is NSDictionary || next is NSArray else { continue }
            let container = next as AnyObject
            guard visited.updateValue(container, forKey: ObjectIdentifier(container)) == nil else { continue }
            guard visited.count <= limit else { throw TooManyContainers() }
            onVisit()
            if let dictionary = container as? NSDictionary {
                var areUsable = true
                dictionary.enumerateKeysAndObjects { key, value, stop in
                    guard let key = key as? NSString, UntrustedText.isUsable(key) else {
                        areUsable = false
                        stop.pointee = true
                        return
                    }
                    if value is NSDictionary || value is NSArray { pending.append(value) }
                }
                guard areUsable else { return false }
            } else if let list = container as? NSArray {
                for value in list where value is NSDictionary || value is NSArray { pending.append(value) }
            }
        }
        return true
    }
}
