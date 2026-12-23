import Foundation
import AgentKit

/// The optional files a project can keep at its root besides Swift sources. They are the source of truth for what they
/// hold, and none of them is a resource: they never enter the app bundle.
public enum ProjectRootFile: String, CaseIterable, Sendable {
    /// Extra and overriding Info.plist keys, as XML.
    case infoPlist = "Info.plist"
    /// Entitlements embedded in an exported app, as XML.
    case entitlements = "App.entitlements"
    /// The app's icon.
    case appIcon = "AppIcon.png"

    /// The most this file may weigh. The plists are hand-written text; the icon is one 1024 px image.
    public var maxBytes: Int {
        switch self {
        case .infoPlist: 256 * 1_024
        case .entitlements: 64 * 1_024
        case .appIcon: 10 * 1_024 * 1_024
        }
    }

    /// Whether the code editor can open it.
    public var isText: Bool { self != .appIcon }
}

extension ProjectRootFile {
    /// Whether Appwright offers `App.entitlements`: the Info screen has its settings, and the agent may edit it and is told
    /// about it. False until a signer test on a phone shows that exported entitlements work. Checkpoints cover the file
    /// either way.
    public static let offersEntitlements = false
}

/// How AgentKit sees these files. Every store that reads, checkpoints or restores a project is given them.
extension ProjectRootFile {
    public static func agentRootFiles(editsEntitlements: Bool = offersEntitlements) -> [RootFile] {
        allCases.map { file in
            let editable = switch file {
            case .infoPlist: true
            case .entitlements: editsEntitlements
            case .appIcon: false
            }
            return RootFile(name: file.rawValue, maxBytes: file.maxBytes, isAgentEditable: editable)
        }
    }
}

public enum ProjectRootFileError: Error, Equatable, AudienceDescribing {
    /// A symbolic or hard link: its bytes belong to something else.
    case link(ProjectRootFile)
    /// A folder, pipe or device with the file's name.
    case notPlainFile(ProjectRootFile)
    case tooLarge(ProjectRootFile)
    case unreadable(ProjectRootFile)
    case writeFailed(ProjectRootFile)

    /// A phrase without a full stop, like the other reasons the share and export alerts put in a sentence.
    public func description(for audience: TextAudience) -> String {
        switch self {
        case .link(let file): LocalizedStringResource("\(file.rawValue) is a link, not a file", bundle: .module, comment: "The value is a file name").string(for: audience)
        case .notPlainFile(let file): LocalizedStringResource("\(file.rawValue) isn't a plain file", bundle: .module, comment: "The value is a file name").string(for: audience)
        case .tooLarge(let file): LocalizedStringResource("\(file.rawValue) is larger than \(AssetSize.label(file.maxBytes))", bundle: .module, comment: "The values are a file name and a size limit").string(for: audience)
        case .unreadable(let file): LocalizedStringResource("\(file.rawValue) couldn't be read", bundle: .module, comment: "The value is a file name").string(for: audience)
        case .writeFailed(let file): LocalizedStringResource("\(file.rawValue) couldn't be written", bundle: .module, comment: "The value is a file name").string(for: audience)
        }
    }
}

/// Access by project folder, for callers that have no store (sharing, a staged import).
extension ProjectRootFile {
    /// The file's bytes; nil when there is none. A link, anything but a plain file, or a file over `maxBytes` is refused.
    public func read(in directory: URL) throws(ProjectRootFileError) -> Data? {
        guard let size = try existingSize(in: directory) else { return nil }
        guard size <= maxBytes else { throw .tooLarge(self) }
        guard size > 0 else { return Data() }
        guard let data = ConfinedFile.read(under: directory, path: [rawValue], maxBytes: maxBytes) else { throw .unreadable(self) }
        return data
    }

    /// Replaces the file whole or not at all: the bytes go to a new hidden file, which is then renamed into place.
    public func write(_ data: Data, in directory: URL) throws(ProjectRootFileError) {
        guard data.count <= maxBytes else { throw .tooLarge(self) }
        _ = try existingSize(in: directory)
        let temporary = ".\(rawValue).\(UUID().uuidString).tmp"
        guard ConfinedFile.create(under: directory, path: [temporary], contents: data) else { throw .writeFailed(self) }
        guard rename(directory.appendingPathComponent(temporary).path, url(in: directory).path) == 0 else {
            _ = ConfinedFile.removeRegular(under: directory, path: [temporary])
            throw .writeFailed(self)
        }
    }

    /// Removes the file. A missing one is fine; a link or anything but a plain file is refused and left alone.
    public func delete(in directory: URL) throws(ProjectRootFileError) {
        guard try existingSize(in: directory) != nil else { return }
        guard ConfinedFile.removeRegular(under: directory, path: [rawValue]) else { throw .writeFailed(self) }
    }

    private func url(in directory: URL) -> URL { directory.appendingPathComponent(rawValue) }

    /// The size of the plain file with this name, nil when nothing has the name, or why it can't be used.
    fileprivate func existingSize(in directory: URL) throws(ProjectRootFileError) -> Int? {
        var info = stat()
        guard lstat(url(in: directory).path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw .unreadable(self)
        }
        switch info.st_mode & S_IFMT {
        case S_IFLNK: throw .link(self)
        case S_IFREG: break
        default: throw .notPlainFile(self)
        }
        guard info.st_nlink == 1 else { throw .link(self) }
        return Int(info.st_size)
    }
}

extension ProjectStore {
    public func readRootFile(_ file: ProjectRootFile, in id: UUID) throws(ProjectRootFileError) -> Data? {
        try file.read(in: directory(id))
    }

    public func writeRootFile(_ file: ProjectRootFile, _ data: Data, in id: UUID) throws(ProjectRootFileError) {
        try file.write(data, in: directory(id))
    }

    public func deleteRootFile(_ file: ProjectRootFile, in id: UUID) throws(ProjectRootFileError) {
        try file.delete(in: directory(id))
    }

    /// The root files the project has, in `allCases` order. One that `readRootFile` refuses because of its type isn't listed.
    public func rootFiles(in id: UUID) -> [ProjectRootFile] {
        ProjectRootFile.allCases.filter { (try? $0.existingSize(in: directory(id))) != nil }
    }
}
