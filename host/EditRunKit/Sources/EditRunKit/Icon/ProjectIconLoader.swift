import CoreGraphics
import Foundation
import Observation

/// The image icons on screen, by project. `refresh` looks at the file (one `lstat`) and decodes it off the main actor only
/// when it is new or has changed, so scrolling the grid never waits for an image.
@MainActor @Observable
public final class ProjectIconLoader {
    /// What to draw for a project.
    public enum Artwork: Equatable {
        /// Its symbol and tint: there is no image, or it can't be used.
        case symbol
        /// There is an image and it isn't ready yet.
        case loading
        case image(CGImage)
    }

    /// The largest icon in the app is 112 points, on a 3x screen.
    public nonisolated static let displayPixels = 336

    private struct Stamp: Equatable {
        let size: off_t, seconds: Int, nanoseconds: Int
    }

    private struct Entry {
        let stamp: Stamp
        var artwork: Artwork
    }

    private var entries: [UUID: Entry] = [:]
    @ObservationIgnored private let directory: (UUID) -> URL
    @ObservationIgnored private let decode: @Sendable (URL) async -> CGImage?
    @ObservationIgnored private var decodes: [UUID: Task<Void, Never>] = [:]

    /// `decode` gets a project's folder and returns its image; nil means the file can't be used.
    public init(directory: @escaping (UUID) -> URL, decode: @escaping @Sendable (URL) async -> CGImage?) {
        self.directory = directory
        self.decode = decode
    }

    public convenience init(directory: @escaping (UUID) -> URL) {
        let decoder = Decoder()
        self.init(directory: directory) { await decoder.image(in: $0) }
    }

    public func artwork(for id: UUID) -> Artwork { entries[id]?.artwork ?? .symbol }

    public func refresh(_ ids: some Sequence<UUID>) { ids.forEach(refresh) }

    public func refresh(_ id: UUID) {
        let folder = directory(id)
        guard let stamp = Self.stamp(in: folder) else {
            if entries[id] != nil { entries[id] = nil }
            return
        }
        guard entries[id]?.stamp != stamp else { return }
        entries[id] = Entry(stamp: stamp, artwork: placeholder(for: id))
        decodes[id] = Task { [decode] in
            let image = await decode(folder)
            // The file may have changed, or gone, while this one was being decoded.
            guard entries[id]?.stamp == stamp else { return }
            entries[id]?.artwork = image.map(Artwork.image) ?? .symbol
            decodes[id] = nil
        }
    }

    /// The bytes of a project's image, for making files at other sizes; nil when it uses its symbol.
    public func usableData(for id: UUID) async -> Data? {
        let folder = directory(id)
        return await Task.detached { ProjectAppIcon.load(in: folder).usableData }.value
    }

    /// Returns once nothing is being decoded.
    func settle() async {
        while let task = decodes.values.first(where: { !$0.isCancelled }) {
            await task.value
            decodes = decodes.filter { $0.value != task }
        }
    }

    /// An image already on screen stays until its replacement is ready.
    private func placeholder(for id: UUID) -> Artwork {
        guard case .image(let image) = artwork(for: id) else { return .loading }
        return .image(image)
    }

    private static func stamp(in folder: URL) -> Stamp? {
        var info = stat()
        guard lstat(folder.appendingPathComponent(ProjectRootFile.appIcon.rawValue).path, &info) == 0 else { return nil }
        return Stamp(size: info.st_size, seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
    }

    /// One image at a time, so a grid full of large ones never holds them all in memory at once.
    private actor Decoder {
        func image(in folder: URL) -> CGImage? {
            ProjectAppIcon.load(in: folder).thumbnail(maxPixels: ProjectIconLoader.displayPixels)
        }
    }
}
