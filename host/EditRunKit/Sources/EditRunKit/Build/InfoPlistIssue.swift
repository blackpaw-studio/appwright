import AgentKit
import Foundation

/// Something a build says about the project's `Info.plist`, worded for the person or for the model.
public protocol InfoPlistIssue: Sendable {
    func diagnostic(for audience: TextAudience) -> Diagnostic
}

/// The project sets a key that is Appwright's, so its value is left out.
public struct InfoPlistWarning: Equatable, InfoPlistIssue {
    public let key: String
    /// Nil when the key couldn't be found in the text.
    public let line: Int?

    public init(key: String, line: Int?) { self.key = key; self.line = line }

    public func diagnostic(for audience: TextAudience) -> Diagnostic {
        .infoPlist(line: line, severity: .warning,
                   message: LocalizedStringResource("Appwright manages \(key), so the value here is ignored", bundle: .module, comment: "The value is an Info.plist key").string(for: audience))
    }
}

/// Why the project's `Info.plist` can't be used. It fails the build the way a compile error does.
public enum InfoPlistError: Error, Equatable, AudienceDescribing, InfoPlistIssue {
    /// A link, a folder, or over the size limit.
    case unreadable(ProjectRootFileError)
    /// `reason` is the parser's text and stays English.
    case malformed(line: Int?, reason: String)
    /// A binary or old-style plist, or not a plist at all.
    case notXML
    case notADictionary
    /// Too big once written into the app, or nested deeper than any real Info.plist.
    case tooLarge
    /// One `UntrustedPlist` refuses, at any depth.
    case unusableKey
    case wrongType(key: String, expected: InfoPlistValueType, line: Int?)

    /// Phrases without a full stop, like the compiler's own messages.
    public func description(for audience: TextAudience) -> String {
        let file = ProjectRootFile.infoPlist.rawValue
        switch self {
        case .unreadable(let error):
            return error.message(for: audience)
        case .malformed(_, let reason):
            return LocalizedStringResource("\(file) isn't a valid property list: \(reason)", bundle: .module, comment: "The values are a file name and an English parser message").string(for: audience)
        case .notXML:
            return LocalizedStringResource("\(file) must be an XML property list in UTF-8", bundle: .module, comment: "The value is a file name").string(for: audience)
        case .notADictionary:
            return LocalizedStringResource("\(file) must have a dictionary at its top level", bundle: .module, comment: "The value is a file name").string(for: audience)
        case .tooLarge:
            return LocalizedStringResource("\(file) is too large or too deeply nested to put in an app", bundle: .module, comment: "The value is a file name").string(for: audience)
        case .unusableKey:
            return LocalizedStringResource("\(file) has a key that is longer than \(String(UntrustedPlist.maxKeyLength)) characters or has too many combining marks in a row", bundle: .module, comment: "The values are a file name and a number").string(for: audience)
        case .wrongType(let key, let expected, _):
            return switch expected {
            case .string: LocalizedStringResource("\(key) must be a string", bundle: .module, comment: "The value is an Info.plist key").string(for: audience)
            case .number: LocalizedStringResource("\(key) must be a number", bundle: .module, comment: "The value is an Info.plist key").string(for: audience)
            case .strings: LocalizedStringResource("\(key) must be an array of strings", bundle: .module, comment: "The value is an Info.plist key").string(for: audience)
            case .dictionary: LocalizedStringResource("\(key) must be a dictionary", bundle: .module, comment: "The value is an Info.plist key").string(for: audience)
            }
        }
    }

    public func diagnostic(for audience: TextAudience) -> Diagnostic {
        .infoPlist(line: line, severity: .error, message: description(for: audience))
    }

    private var line: Int? {
        switch self {
        case .malformed(let line, _), .wrongType(_, _, let line): line
        case .unreadable, .notXML, .notADictionary, .tooLarge, .unusableKey: nil
        }
    }

    /// The parser quotes the file in its message, so a hostile file could make it as long as the file is.
    private static let maxReasonLength = 200

    static func malformed(by error: any Error) -> InfoPlistError {
        let text = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? ""
        let line = text.matches(of: #/(?:at|on) line (\d{1,9})/#).last.flatMap { Int($0.1) }
        // Counted in scalars: one character can carry any number of combining marks.
        let start = String(text.unicodeScalars.prefix(maxReasonLength))
        return .malformed(line: line, reason: start.utf8.count == text.utf8.count ? text : start + "…")
    }
}

extension Diagnostic {
    /// Line 0 is how a diagnostic says "the file as a whole".
    fileprivate static func infoPlist(line: Int?, severity: Severity, message: String) -> Diagnostic {
        Diagnostic(file: ProjectRootFile.infoPlist.rawValue, line: line ?? 0, column: line == nil ? 0 : 1, severity: severity, message: message)
    }
}

extension ProjectRootFile {
    /// The project's `Info.plist`: its bytes and what they say, or nil when there is none.
    public static func readInfoPlist(in directory: URL) throws(InfoPlistError) -> (data: Data, plist: ProjectInfoPlist)? {
        let data: Data?
        do { data = try infoPlist.read(in: directory) } catch { throw .unreadable(error) }
        guard let data else { return nil }
        return (data, try InfoPlistMerge.parse(data))
    }
}
