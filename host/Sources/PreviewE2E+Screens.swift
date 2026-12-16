#if DEBUG
import EditRunKit
import Runestone
import UIKit

/// `--screens`: every state of the pane on the real project screen, with real builds and guests, for a person to look at.
/// The script starts it with the marker a host crash leaves, so the first state is the one after a crash.
extension PreviewE2E {
    private static let screensFile = "WeatherCard.swift"
    private static let settleTime: Duration = .milliseconds(900)

    /// A plausible card, so the screenshots look like someone's project. `startDelay` holds its first frame back.
    private static func weatherCard(temperature: Int = 24, startDelay: Int = 0, body: String? = nil) -> String {
        """
        import SwiftUI

        struct WeatherCard: View {
            let city: String
            let temperature: Int

            var body: some View {
                VStack(spacing: 8) {
                    Image(systemName: "cloud.sun.fill")
                        .font(.system(size: 48))
                        .symbolRenderingMode(.multicolor)
                    Text("\\(temperature)°").font(.largeTitle.bold())
                    Text(city).foregroundStyle(.secondary)
                }
                .padding(24)
                .background(.blue.opacity(0.15), in: .rect(cornerRadius: 24))
            }
        }

        private func card(_ city: String, _ temperature: Int) -> some View {
            Thread.sleep(forTimeInterval: \(startDelay))
            return WeatherCard(city: city, temperature: temperature)
        }

        #Preview("Lisbon") {
            \(body ?? "card(\"Lisbon\", \(temperature))")
        }

        #Preview("Oslo") {
            card("Oslo", 3)
        }

        """
    }

    func runScreens(_ launcher: GuestLauncher) async throws {
        let workspace = try PreviewE2EWorkspace()
        try workspace.store.replaceSources(of: workspace.projectID, with: [
            (name: "App.swift", contents: try workspace.text(of: "App.swift")),
            (name: Self.screensFile, contents: Self.weatherCard(startDelay: 5)),
        ])
        harness.trace.holdsPreviewBuilds = true
        harness.paneEnvironment = EditorEnvironment.live(launcher: launcher, arguments: DebugLaunch.arguments)
        harness.paneProjectID = workspace.projectID
        guard await Self.wait(60, until: { harness.paneDriver?.isOpen == true && harness.paneModel != nil }),
              let editor = harness.paneModel, let driver = harness.paneDriver else {
            return write([Check(name: "the pane opens", pass: false, detail: "")])
        }
        var checks: [Check] = []
        /// Waits for the state, lets it settle and has the script take it.
        func shot(_ name: String, _ isThere: @escaping @MainActor (PreviewPaneDisplay) -> Bool) async {
            let reached = await Self.wait(90) { driver.state.display.map(isThere) ?? false }
            try? await Task.sleep(for: Self.settleTime)
            await shoot("shot-\(name)")
            let held = driver.state.display.map(isThere) ?? false
            checks.append(Check(name: name, pass: reached && held, detail: "\(String(describing: driver.state.display?.status))"))
        }
        func edit(_ text: String) { editor.textChanged(text, in: Self.screensFile) }
        func live(_ display: PreviewPaneDisplay) -> Bool { display.status == .live && !launcher.previewCover.state.isCovering }

        await shot("01-paused-after-crash") { $0.status == .pausedAfterCrash }
        driver.resume()
        await shot("02-building-first") { $0.status == .building && !$0.showsGuest }
        harness.trace.holdsPreviewBuilds = false
        await shot("03-starting") { $0.status == .starting }
        await shot("04-live", live)

        edit(Self.weatherCard())
        _ = await Self.wait(60) { driver.state.build != nil }
        _ = await Self.wait(60) { driver.state.display.map(live) ?? false }
        harness.trace.holdsPreviewBuilds = true
        edit(Self.weatherCard(temperature: 27))
        await shot("05-updating") { $0.status == .building && $0.showsGuest && $0.isBusy }
        harness.trace.holdsPreviewBuilds = false
        _ = await Self.wait(60) { driver.state.display.map(live) ?? false }

        let broken = Self.weatherCard(temperature: 27, body: "card(\"Lisbon\", \"warm\").foo()") + "let humidity: Int = \"high\"\n"
        edit(broken)
        await shot("06-build-failed") { !$0.errors.isEmpty && $0.showsGuest && !$0.isBusy }
        mark("hid", "tap-label Preview errors\n")
        _ = await Self.wait(30) { !FileManager.default.fileExists(atPath: output.appendingPathComponent("hid").path) }
        await shot("07-build-failed-errors") { !$0.errors.isEmpty && $0.showsGuest }
        edit(Self.weatherCard(temperature: 27))
        _ = await Self.wait(60) { driver.state.display.map(live) ?? false }

        driver.pause()
        await shot("08-paused") { $0.status == .paused(isOutOfDate: false) }
        edit(Self.weatherCard(temperature: 30))
        await shot("09-paused-out-of-date") { $0.status == .paused(isOutOfDate: true) }
        driver.resume()
        _ = await Self.wait(60) { driver.state.display.map(live) ?? false }

        driver.agentStarted()
        await shot("10-agent-working") { $0.status == .agentWorking && $0.showsGuest }
        driver.agentEnded()
        _ = await Self.wait(5) { driver.state.build != nil }
        _ = await Self.wait(60) { driver.state.display.map(live) ?? false }

        // With the keyboard up the iPhone's sheet shares the screen with it and the editor.
        if UIDevice.current.userInterfaceIdiom == .phone, let editor = PaneScreen(launcher: launcher, model: editor, driver: driver).editor {
            editor.becomeFirstResponder()
            try? await Task.sleep(for: .seconds(1))
            await shot("15-typing", live)
            editor.resignFirstResponder()
            try? await Task.sleep(for: .seconds(1))
        }

        edit(Self.weatherCard(body: "let cities: [String] = []\n    Text(cities[0])"))
        await shot("11-stopped") { if case .stopped = $0.status { true } else { false } }
        driver.agentStarted()
        await shot("12-agent-working-no-preview") { $0.status == .agentWorking && !$0.showsGuest }
        edit(broken)
        driver.agentEnded()
        await shot("13-first-build-failed") { !$0.errors.isEmpty && !$0.showsGuest && !$0.isBusy }
        editor.select("App.swift")
        await shot("14-no-previews") { $0.status == .noPreviews }
        harness.paneWanted = false
        launcher.stop()
        write(checks)
    }
}
#endif
