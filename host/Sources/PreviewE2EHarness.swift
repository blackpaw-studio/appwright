#if DEBUG
import EditRunKit
import SwiftUI

/// Where the scenario shows an inline guest, standing in for Phase 1's pane (iPad) and sheet (iPhone).
@MainActor @Observable
final class PreviewE2EHarness {
    enum Host { case none, pane, sheet }

    static let paneOrigin = CGPoint(x: 20, y: 80)

    /// The scenario starts once per process: SwiftUI may rebuild its screen (a guest cover over it does), and the copy
    /// must neither run the scenario again nor show a harness the scenario isn't driving.
    private(set) var hasStarted = false
    @ObservationIgnored var presenter: GuestCoverPresenter?
    func claimStart() -> Bool {
        defer { hasStarted = true }
        return !hasStarted
    }

    var host = Host.none
    /// `--arbitration`: the order the real build pipeline ran builds in.
    let trace = ArbitrationTrace()
    /// `--pane`: the real editor, and the width class its screen is forced to (nil: the device's own), which moves the
    /// preview between the inspector column and the sheet.
    var paneEnvironment: EditorEnvironment?
    var paneProjectID: UUID?
    var sizeClass: UserInterfaceSizeClass?
    /// `--pane`: whether the editor's preview pane is wanted open; the scenario closes it.
    var paneWanted: Bool?
    var agentSheetWanted: Bool?
    var notesSheetWanted: Bool?
    /// The editor's model, so the scenario can type into it.
    var paneModel: ProjectEditorModel?
    /// The editor's preview driver, so the scenario can read what the pane shows and use its controls.
    var paneDriver: PreviewDriver<PreviewBuild>?
    var paneSize = CGSize(width: 300, height: 380)
    var detent = PresentationDetent.medium
}

struct PreviewE2EHarnessView: View {
    @Bindable var harness: PreviewE2EHarness
    let launcher: GuestLauncher

    private var guest: UIViewController? { launcher.presentation == .inline ? launcher.guestController : nil }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(.secondarySystemBackground)
            if harness.host == .pane, let guest {
                GuestContainer(guest: guest)
                    .frame(width: harness.paneSize.width, height: harness.paneSize.height)
                    .clipped()
                    .offset(x: PreviewE2EHarness.paneOrigin.x, y: PreviewE2EHarness.paneOrigin.y)
            }
        }
        .ignoresSafeArea()
        // The setter only closes a sheet that is still wanted: a scenario that has already moved the guest back to the
        // pane must not be reset to .none by the sheet finishing its dismissal.
        .sheet(isPresented: .init(get: { harness.host == .sheet }, set: { if !$0, harness.host == .sheet { harness.host = .none } })) {
            Group {
                if let guest { GuestContainer(guest: guest).ignoresSafeArea() } else { Color.clear }
            }
            .presentationDetents([.medium, .large], selection: $harness.detent)
            .presentationBackgroundInteraction(.enabled)
        }
    }
}
#endif
