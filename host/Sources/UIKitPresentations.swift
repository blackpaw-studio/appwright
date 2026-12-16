import EditRunKit
import UIKit

/// What UIKit has on screen, for `PresentationIdle`.
enum UIKitPresentations {
    /// Some window has a sheet presented over its root, or still going down.
    @MainActor static var isPresentingAnything: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController }.isEmpty == false
    }

    /// Returns once UIKit has nothing presented (or something has stayed up for about five seconds).
    @MainActor static func waitUntilIdle() async {
        await PresentationIdle.wait(isPresentingAnything: { isPresentingAnything })
    }
}
