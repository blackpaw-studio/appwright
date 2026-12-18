#if DEBUG
import AgentKit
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

        // What a tests launch reports about the guest it replaced: the user's app, never a preview.
        func testsLaunch() async -> TestGuestEnd {
            let ended = Task { await launcher.launchTests(guest: app.guest, projectID: projectID, runDirectory: app.run, filter: nil, onLaunchID: { _ in }, onStarted: {}) }
            _ = await Self.wait(10) { launcher.runningProjectID == nil && launcher.previewProjectID == nil && stub.isRunning }
            launcher.stop()
            return await ended.value
        }
        let previewing = Task { await launcher.launchPreview(guest: preview.guest, projectID: projectID, runDirectory: preview.run) }
        check("tests: a preview runs on the stub", await Self.wait(10) { launcher.previewProjectID == projectID && stub.isRunning }, "")
        let overPreview = await testsLaunch()
        check("a tests launch over a preview doesn't say it stopped the app", !overPreview.stoppedRunningApp, "\(overPreview.kind)")
        _ = await previewing.value

        await launcher.launch(guest: app.guest, projectID: projectID, runDirectory: app.run, editStartedAt: nil)
        let overApp = await testsLaunch()
        check("a tests launch over the user's app says it stopped it", overApp.stoppedRunningApp, "\(overApp.kind)")
    }
}
#endif
