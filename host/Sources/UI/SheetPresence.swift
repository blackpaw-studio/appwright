import SwiftUI
import UIKit

/// Whether a sheet is presented in UIKit. Its content appearing says less: a full-screen cover over a sheet takes the
/// content off screen while the sheet stays presented, and a sheet iOS dropped never made any content at all.
@MainActor final class SheetPresence {
    private weak var anchor: UIViewController?

    /// A controller of the sheet has a presenter, which it keeps while covered and loses once it is dismissed.
    var isPresented: Bool {
        var controller = anchor
        while let current = controller {
            if current.presentingViewController != nil { return true }
            controller = current.parent
        }
        return false
    }

    fileprivate func anchor(to controller: UIViewController) { anchor = controller }
}

/// Put in a sheet's content (as a background) to tell its `SheetPresence` where the sheet is.
struct SheetPresenceReader: UIViewControllerRepresentable {
    let presence: SheetPresence

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        presence.anchor(to: controller)
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
