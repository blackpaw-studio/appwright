import Foundation

public struct CacheFileInfo: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case file, directory, link }
    public let kind: Kind
    public let size: Int64
    public let created: Date
}

/// The file operations clearing needs. None of them follows a symlink.
public protocol CacheFiles: Sendable {
    /// Everything directly inside `directory`, hidden files included; empty when it can't be read.
    func contents(of directory: URL) -> [URL]
    /// The item itself, never what a link points to; nil when there is nothing there.
    func info(of url: URL) -> CacheFileInfo?
    func remove(_ url: URL) throws
    /// Removes `url` only if it is an empty folder, as one step.
    func removeEmptyDirectory(_ url: URL)
}

public struct LiveCacheFiles: CacheFiles {
    public init() {}

    public func contents(of directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.map { directory.appendingPathComponent($0) }
    }

    public func info(of url: URL) -> CacheFileInfo? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let kind: CacheFileInfo.Kind = switch attributes[.type] as? FileAttributeType {
        case .typeDirectory?: .directory
        case .typeSymbolicLink?: .link
        default: .file
        }
        return CacheFileInfo(kind: kind, size: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
                             created: attributes[.creationDate] as? Date ?? .distantPast)
    }

    public func remove(_ url: URL) throws { try FileManager.default.removeItem(at: url) }

    public func removeEmptyDirectory(_ url: URL) { _ = rmdir(url.path) }
}
