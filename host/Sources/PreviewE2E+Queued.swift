#if DEBUG
import EditRunKit
import Foundation
import UIKit

extension PreviewE2E {
    /// A preview launched while the app is still exiting waits for it; stopping the preview then must end it as stopped,
    /// not as a failed launch. The real runtime exits at once, so this runs on a launcher of its own over the stub
    /// runtime, whose guest can be held in its exit.
    func checkQueuedStop(app: (guest: GuestPackage, run: URL), preview: (guest: GuestPackage, run: URL), projectID: UUID,
                         check: (String, Bool, String) -> Void) async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("queued-stop-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let stub = StubGuestRuntime()
        let launcher = GuestLauncher(runtime: stub, certificate: { nil }, installRoot: root)

        // The stub guest starts once its controller's view loads, which nothing here shows on screen.
        let loader = Task { @MainActor in
            while !Task.isCancelled {
                launcher.guestController?.loadViewIfNeeded()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        defer { loader.cancel() }
        await launcher.launch(guest: app.guest, projectID: projectID, runDirectory: app.run, editStartedAt: nil)
        check("queued: the app runs on the stub", launcher.runningProjectID == projectID, "")

        stub.holdsExits = true
        let queued = Task { await launcher.launchPreview(guest: preview.guest, projectID: projectID, runDirectory: preview.run) }
        await Task.yield()
        check("queued: the preview counts as launching while the app exits", launcher.previewProjectID == projectID, "")
        launcher.stopPreview()
        stub.holdsExits = false
        stub.stop()
        let end = await queued.value
        check("stopping a preview queued behind an exiting app ends it as stopped", end == .stopped, "\(end)")
        check("that stop is the preview's exit", launcher.previewExit?.reason == .stopped, "\(String(describing: launcher.previewExit))")
        check("nothing of that preview is left", launcher.previewProjectID == nil && launcher.guestController == nil,
              "\(String(describing: launcher.previewProjectID))")
    }
}
#endif
