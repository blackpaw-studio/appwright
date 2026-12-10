import Foundation

public enum ProjectAssetError: Error, Equatable, LocalizedError {
    case notFound(String)
    public var errorDescription: String? {
        switch self {
        case .notFound(let name): "No asset named \(name)."
        }
    }
}

/// A project's `Assets/` folder. Plain value type over a directory; the disk is the only state, so `ProjectStore.load`
/// derives `assetOrder` from `list()` and nothing here needs to touch the manifest.
public struct ProjectAssetStore: Sendable {
    public static let folderName = "Assets"
    public static let tempFolderName = ".tmp"

    public let directory: URL
    /// Same volume as `directory`, so `commit` is an atomic move.
    public let tempDirectory: URL

    public init(directory: URL, tempDirectory: URL) {
        self.directory = directory
        self.tempDirectory = tempDirectory
    }

    /// Every recognised file in the folder, by name. Files with an unknown extension or a bad name are ignored.
    public func list() -> [ProjectAsset] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.sorted().compactMap { name in
            guard AssetName.isPlainName(name), let kind = AssetKind(fileName: name),
                  let size = (try? fm.attributesOfItem(atPath: directory.appendingPathComponent(name).path))?[.size] as? Int
            else { return nil }
            return ProjectAsset(name: name, bytes: size, kind: kind)
        }
    }

    public func totalBytes() -> Int { list().reduce(0) { $0 + $1.bytes } }

    public func write(name: String, data: Data) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    public func delete(name: String) throws {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ProjectAssetError.notFound(name) }
        try FileManager.default.removeItem(at: url)
    }

    /// The first `limit` bytes of the asset.
    public func read(name: String, limit: Int) throws -> Data {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ProjectAssetError.notFound(name) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: limit) ?? Data()
    }

    /// A fresh empty file under `.tmp/` for a streamed download to fill.
    public func makeTempFile() throws -> URL {
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        let url = tempDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }

    /// Moves `temp` into the folder as `name`, replacing any existing asset of that name.
    public func commit(temp: URL, as name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: target)
        }
    }

    /// A temp file untouched this long belongs to a download that died. It is far past the 60 s download timeout, so a
    /// live download (which keeps writing) is never swept.
    public static let staleTempAge: TimeInterval = 15 * 60

    /// Removes temp files left by downloads that never finished: those not modified in `staleTempAge`. A project load
    /// can happen while a background download is still writing, so fresh files stay.
    public func purgeTemp(now: Date = Date()) {
        let fm = FileManager.default
        let cutoff = now.addingTimeInterval(-Self.staleTempAge)
        let files = (try? fm.contentsOfDirectory(at: tempDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            // An unreadable date is treated as stale: it can't be a download that is still writing.
            if modified.map({ $0 < cutoff }) ?? true { try? fm.removeItem(at: file) }
        }
    }
}
