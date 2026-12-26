import EditRunKit
import Foundation

extension CacheClearModel {
    /// The app's caches behind the build lock. Call at launch: scratch files older than this are abandoned downloads.
    static func live() -> CacheClearModel {
        CacheClearModel(cache: AppCache(caches: BuildPaths.live().caches, launchedAt: Date()), toolchain: ToolchainLock.gate)
    }
}
