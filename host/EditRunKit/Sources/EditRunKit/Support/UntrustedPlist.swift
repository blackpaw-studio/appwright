import Foundation

/// The one way to parse a property list that someone else may have written: an imported repo's, a project's, a guest's.
///
/// Foundation's parser takes any key. Swift doesn't: hashing or comparing a `String` normalizes it first, and a long run of
/// combining marks makes that quadratic, so one 256 KB key holds a build up for minutes. A dictionary cast to `[String: Any]`
/// hashes all its keys, so they are measured here first, while they are still `NSString`s.
enum UntrustedPlist {
    /// A key that breaks the rule in `UntrustedText`, at any depth.
    struct UnusableKey: Error, Equatable {}

    /// Tests only: stands in for Foundation's parser, to hand back a tree that records what is done to it.
    @TaskLocal static var parserForTests: (@Sendable (Data) -> Any)?

    /// The root value with every key in it checked. Throws `UnusableKey`, or Foundation's own error for what doesn't parse.
    static func read(_ data: Data) throws -> (root: Any, format: PropertyListSerialization.PropertyListFormat) {
        var format = PropertyListSerialization.PropertyListFormat.xml
        let root = try parserForTests?(data) ?? PropertyListSerialization.propertyList(from: data, format: &format)
        guard hasOnlyUsableKeys(root) else { throw UnusableKey() }
        return (root, format)
    }

    /// `root` when it is a dictionary, whatever the format.
    static func dictionary(_ data: Data) -> [String: Any]? {
        (try? read(data))?.root as? [String: Any]
    }

    /// Enumerating hands out the `NSString` itself. Pending containers are a list, not recursion: the nesting is the file's.
    private static func hasOnlyUsableKeys(_ root: Any) -> Bool {
        var pending = [root]
        while let next = pending.popLast() {
            if let dictionary = next as? NSDictionary {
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
            } else if let list = next as? NSArray {
                for value in list where value is NSDictionary || value is NSArray { pending.append(value) }
            }
        }
        return true
    }
}
