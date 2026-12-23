import Testing
import Foundation

/// A string that records every way its text can be read. Bridging to a Swift `String`, hashing and comparing all have
/// to go through one of these; `length` is the only call that costs nothing.
final class SpyString: @unchecked Sendable {
    private(set) var measured = 0
    private(set) var touched: [String] = []
    private(set) var string: NSString = ""

    func reset() { measured = 0; touched = [] }

    /// Swift can't subclass `NSString` (it requires an initializer that can't be overridden), so the runtime does.
    init(_ text: String) throws {
        let text = text as NSString
        let subclass: AnyClass = try #require(objc_allocateClassPair(NSString.self, "SpyString-\(UUID().uuidString)", 0))
        func override(_ selector: Selector, _ block: Any) throws {
            let method = try #require(class_getInstanceMethod(NSString.self, selector))
            class_addMethod(subclass, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method))
        }
        let length: @convention(block) (AnyObject) -> Int = { [unowned self] _ in measured += 1; return text.length }
        let character: @convention(block) (AnyObject, Int) -> unichar = { [unowned self] _, index in
            touched.append("character"); return text.character(at: index)
        }
        let characters: @convention(block) (AnyObject, UnsafeMutablePointer<unichar>, NSRange) -> Void = { [unowned self] _, buffer, range in
            touched.append("getCharacters"); text.getCharacters(buffer, range: range)
        }
        let hash: @convention(block) (AnyObject) -> Int = { [unowned self] _ in touched.append("hash"); return text.hash }
        let isEqual: @convention(block) (AnyObject, AnyObject?) -> Bool = { [unowned self] me, other in
            touched.append("isEqual"); return me === other
        }
        // A copy is returned retained.
        let copy: @convention(block) (AnyObject, OpaquePointer?) -> UnsafeMutableRawPointer = { [unowned self] me, _ in
            touched.append("copy"); return Unmanaged.passRetained(me).toOpaque()
        }
        try override(#selector(getter: NSString.length), length)
        try override(#selector(NSString.character(at:)), character)
        try override(#selector(NSString.getCharacters(_:range:)), characters)
        try override(#selector(getter: NSObjectProtocol.hash), hash)
        try override(#selector(NSObjectProtocol.isEqual(_:)), isEqual)
        try override(#selector(NSCopying.copy(with:)), copy)
        objc_registerClassPair(subclass)
        string = try #require(class_createInstance(subclass, 0) as? NSString)
    }
}
