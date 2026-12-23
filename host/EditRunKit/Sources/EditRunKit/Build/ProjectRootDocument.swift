import AgentKit
import Foundation

/// One of the project's plist files as the settings screen edits it: a value whose edits return a new one and keep every
/// key the screen doesn't show. A file that can't be read is no document, so nothing can be saved over it.
public protocol ProjectRootDocument {
    static var file: ProjectRootFile { get }
    /// Every key in the file, protected and unknown ones included.
    var values: [String: Any] { get }
    init(values: [String: Any])
    /// Throws what a build or an export would say about the file.
    init(parsing data: Data) throws
}

extension ProjectRootDocument {
    /// What a project without the file has.
    public init() { self.init(values: [:]) }

    /// The XML to save; nil when no key is left and the file should go. Throws when a build or
    /// an export would refuse the result, as for one that is too large.
    public func encoded() throws -> Data? {
        guard !values.isEmpty else { return nil }
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
        _ = try Self(parsing: data)
        return data
    }

    /// With `key` set to `value`, or without it for nil.
    func setting(_ key: String, to value: Any?) -> Self {
        let others = values.filter { $0.key != key }
        return Self(values: value.map { others.merging([key: $0]) { $1 } } ?? others)
    }
}

/// Why a value typed in the settings screen can't be saved.
public enum ProjectRootEditError: Error, Equatable, LocalizedError {
    case invalidVersion
    case invalidAppGroup

    public var errorDescription: String? {
        switch self {
        case .invalidVersion: String(localized: "Use up to three numbers separated by periods, like 1.2.", bundle: .module)
        case .invalidAppGroup: String(localized: "Start with “group.” and use only letters, numbers, hyphens and periods.", bundle: .module, comment: "How an App Group identifier has to look; “group.” is literal")
        }
    }
}

extension ProjectStore {
    /// The project's document, empty when there is no file.
    public func readDocument<Document: ProjectRootDocument>(_ type: Document.Type, in id: UUID) throws -> Document {
        try readRootFile(Document.file, in: id).map(Document.init(parsing:)) ?? Document()
    }

    /// Applies `change` to the file as it is now, so an edit never brings back what a screen read earlier. An edit that
    /// changes nothing leaves the bytes alone: writing drops comments and layout.
    public func editDocument<Document: ProjectRootDocument>(_ type: Document.Type, in id: UUID,
                                                            _ change: (Document) throws -> Document) throws -> Document {
        let current = try readDocument(type, in: id)
        let edited = try change(current)
        let data = try edited.encoded()
        guard data != (try current.encoded()) else { return current }
        if let data { try writeRootFile(Document.file, data, in: id) } else { try deleteRootFile(Document.file, in: id) }
        return edited
    }

    /// Gives the editor a plist to open. One that exists stays as it is, whatever it holds.
    public func createPlistIfMissing(_ file: ProjectRootFile, in id: UUID) throws {
        guard try readRootFile(file, in: id) == nil else { return }
        try writeRootFile(file, Data(Self.emptyPlist.utf8), in: id)
    }

    /// Laid out for someone to type between the tags; the plist writer would give `<dict/>`.
    private static let emptyPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        </dict>
        </plist>

        """
}
