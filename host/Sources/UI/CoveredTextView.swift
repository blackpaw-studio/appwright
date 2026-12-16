import Runestone
import UIKit

/// The code editor's text view, partly covered from the bottom. Its inset follows from its height at any moment: as the
/// keyboard comes up, the view is short before SwiftUI sends what is visible of it. With an inset kept from the taller view
/// nothing would be, and Runestone, which scrolls to the cursor just then, would scroll past it.
final class CoveredTextView: TextView {
    /// The part that stays in view above the cover. Nil: all of it.
    var visibleHeight: CGFloat? { didSet { updateInset() } }

    /// Never none: a line scrolled into view above the keyboard would touch it.
    private static let minimumInset: CGFloat = 8

    override var frame: CGRect { didSet { if frame.height != oldValue.height { updateInset() } } }
    override var bounds: CGRect { didSet { if bounds.height != oldValue.height { updateInset() } } }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateInset()
    }

    private func updateInset() {
        // The scroll view adds the safe area itself.
        let covered = visibleHeight.map { max(0, bounds.height - safeAreaInsets.bottom - $0) } ?? 0
        let inset = max(covered, Self.minimumInset)
        guard contentInset.bottom != inset else { return }
        contentInset.bottom = inset
        verticalScrollIndicatorInsets.bottom = covered
    }
}
