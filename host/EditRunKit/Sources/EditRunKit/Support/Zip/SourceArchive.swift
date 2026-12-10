import Foundation

/// What a shared project's `project.json` holds: the name, icon and template, nothing machine- or account-specific
/// (no bundle ID, no approved domains).
public struct SharedProjectManifest: Codable, Equatable, Sendable {
    public let name: String
    public let icon: AppIcon
    public let template: ProjectTemplate?

    public init(project: Project) {
        name = project.name
        icon = project.icon
        template = project.template
    }
}

public enum SourceArchiveError: Error, Equatable, LocalizedError {
    case symlink, hardLink, notPlainFile, tooLarge, unreadable

    public var errorDescription: String? {
        switch self {
        case .symlink: "the project contains a symbolic link"
        case .hardLink: "the project contains a hard-linked file"
        case .notPlainFile: "the project contains a file that isn't a plain file"
        case .tooLarge: "the project is too large to share (50 MB at most)"
        case .unreadable: "a file in the project could not be read"
        }
    }
}

/// The zip behind Share Source…: a project's source and nothing else. The entry list is explicit, so chats,
/// checkpoints, attachments, build records and the bundle ID are left out by construction. Everything sits under one
/// folder named after the project. Symlinks, hard links and special files are refused as they are in an export.
public enum SourceArchive {
    public static let manifestName = "project.json"

    /// The suggested file name: `<Name>-source.zip`, with path separators made safe.
    public static func fileName(for project: Project) -> String { folderName(for: project) + "-source.zip" }

    public static func entries(project: Project, dir: URL) throws -> [ZipWriter.Entry] {
        let folder = folderName(for: project)
        var entries = [ZipWriter.Entry.directory(folder)]
        for name in project.fileOrder {
            entries.append(.file("\(folder)/\(name)", url: dir.appendingPathComponent(name), executable: false))
        }
        do {
            let assets = dir.appendingPathComponent(ProjectAssetStore.folderName)
            entries += try BundleZipEntries.entries(of: assets, under: "\(folder)/\(ProjectAssetStore.folderName)", limits: .source)
        } catch BundleZipError.notFound {
            // No assets folder: nothing to include.
        } catch let error as BundleZipError {
            throw describe(error)
        }
        for (source, name) in [(dir.appendingPathComponent(PackagesResolved.fileName), PackagesResolved.fileName),
                               (dir.appendingPathComponent("agent/\(ProjectNotes.fileName)"), ProjectNotes.fileName)]
        where (try? FileManager.default.attributesOfItem(atPath: source.path)) != nil {
            entries.append(.file("\(folder)/\(name)", url: source, executable: false))
        }
        let manifest = JSONEncoder()
        manifest.outputFormatting = [.prettyPrinted, .sortedKeys]
        entries.append(.file("\(folder)/\(manifestName)", data: try manifest.encode(SharedProjectManifest(project: project)), executable: false))
        return entries
    }

    /// Writes the archive to `url`, replacing what is there; a failure leaves nothing at `url`.
    public static func write(project: Project, dir: URL, to url: URL) throws {
        let entries = try entries(project: project, dir: dir)
        do {
            try ZipWriter.write(entries, to: url, limits: .source)
        } catch let error as ZipWriter.ZipError {
            switch error {
            case .tooLarge: throw SourceArchiveError.tooLarge
            case .invalidName, .unsupportedSource: throw SourceArchiveError.notPlainFile
            case .changedWhileReading: throw SourceArchiveError.unreadable
            }
        }
    }

    /// The project's name as one safe path component: no separators or colons, no `..`, never empty.
    static func folderName(for project: Project) -> String {
        var name = project.name
        for unsafe in ["/", "\\", ":", "\0"] { name = name.replacingOccurrences(of: unsafe, with: "-") }
        name = String(name.drop { $0 == "." }).replacingOccurrences(of: "..", with: "-")
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Project" : name
    }

    private static func describe(_ error: BundleZipError) -> SourceArchiveError {
        switch error {
        case .symlink: .symlink
        case .hardLink: .hardLink
        case .unsupported: .notPlainFile
        case .tooLarge: .tooLarge
        case .notFound, .unreadable: .unreadable
        }
    }
}
