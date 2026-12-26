import EditRunKit
import Foundation

extension CacheClearModel {
    /// The app's caches, kept while any build is under way or the compiler is taken. Call at launch: scratch files older than this are abandoned downloads.
    static func live() -> CacheClearModel {
        CacheClearModel(cache: AppCache(caches: BuildPaths.live().caches, launchedAt: Date()), toolchain: BuildActivity.app.gate(over: ToolchainLock.gate))
    }
}
