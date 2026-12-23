import Foundation
import AgentKit

extension BuildInputs {
    /// Which `Info.plist` a digest describes.
    public enum InfoPlistSource: Sendable {
        /// The file as it is now.
        case live
        /// What a build read when it started; nil when there was no file.
        case built(Data?)
    }
}

extension ProjectStore {
    /// What a build of `project` would read, without building. A build passes its snapshot `sources` so the digest
    /// describes exactly what was compiled even if the project is edited mid-build; nil reads the live files.
    /// `pins` are the package pins the build actually linked; nil reads `Packages.resolved` now. A build passes its own,
    /// because an update that lands mid-build would otherwise be recorded for a binary that doesn't contain it.
    /// `infoPlist` is the same idea: a build passes the bytes it read.
    /// Files are read lazily by `InputsDigest.compute`, memory-mapped so a large asset isn't copied into the heap.
    public func buildInputs(for project: Project, sources: [URL]? = nil,
                            pins: [PackagesResolved.Pin]? = nil,
                            infoPlist: BuildInputs.InfoPlistSource = .live) throws -> BuildInputs {
        let dir = directory(project.id)
        func file(_ name: String, at url: URL) -> BuildInputs.File {
            BuildInputs.File(name: name, load: { try Data(contentsOf: url, options: .mappedIfSafe) })
        }
        let sourceFiles = (sources ?? project.fileOrder.map { dir.appendingPathComponent($0) })
            .map { file($0.lastPathComponent, at: $0) }
        let assetsDir = assetStore(for: project.id).directory
        let assetFiles = assetStore(for: project.id).list().map { file($0.name, at: assetsDir.appendingPathComponent($0.name)) }
        let plist: Data? = switch infoPlist {
        case .live: try readRootFile(.infoPlist, in: project.id)
        case .built(let data): data
        }
        return BuildInputs(bundleID: project.bundleID, settings: project.build, sources: sourceFiles, assets: assetFiles,
                           pins: try pins ?? PackagesResolved.load(from: dir).pins, infoPlist: plist)
    }
}
