import AgentKit
import EditRunKit
import SwiftUI

/// The project's configuration in one sheet, pushed from here instead of listed in the project's ⋯ menu.
/// Each row says its current value, so checking one doesn't need a push. Build Status isn't here: it covers every project, so it
/// sits beside this in the menu.
struct ProjectSettingsSheet: View {
    let env: EditorEnvironment
    let model: ProjectEditorModel
    let packages: PackagesModel?
    let notifications: GuestNotificationScheduler?
    let minimumOSLabel: String
    let isLocked: Bool
    /// The settings as the sheet opened, set once the first refresh has loaded them; the presenter compares it on dismiss.
    @Binding var baseline: ProjectSettingsSnapshot?

    private enum Screen: Hashable { case packages, buildSettings, network, notifications }

    @State private var sdkVersion = ""
    @State private var scheduledCount = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let packages {
                        row(.packages, SettingsIcon(symbol: "shippingbox", color: .brown), "Packages", ProjectSettingsSummary.count(packages.roots.count))
                    }
                    row(.buildSettings, SettingsIcon(symbol: "slider.horizontal.3", color: .gray), "Build Settings", sdkVersion)
                }
                Section {
                    row(.network, SettingsIcon(symbol: "globe", color: .blue), "Network Access", ProjectSettingsSummary.count(model.project.allowedDomains.count))
                    row(.notifications, SettingsIcon(symbol: "bell.fill", color: .red), "Notifications", ProjectSettingsSummary.count(scheduledCount))
                }
            }
            .settingsAccessibilityLayout()
            .navigationTitle("Project Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCloseButton() } }
            .navigationDestination(for: Screen.self) { destination($0) }
            // Back from a pushed screen: its value may have changed.
            .onAppear { Task { await refresh() } }
        }
        .onChange(of: isLocked) { _, locked in if !locked { Task { await refresh() } } }
    }

    private func row(_ screen: Screen, _ icon: SettingsIcon, _ title: LocalizedStringResource, _ value: String) -> some View {
        NavigationLink(value: screen) { SettingsRow(icon: icon, title: title, value: value) }
    }

    @ViewBuilder private func destination(_ screen: Screen) -> some View {
        switch screen {
        case .packages:
            if let packages { PackagesSheet(model: packages, isLocked: isLocked, isEmbedded: true) }
        case .buildSettings:
            BuildSettingsView(store: env.store, projectID: model.project.id, minimumOSLabel: minimumOSLabel,
                              isLocked: isLocked, isEmbedded: true)
        case .network:
            NetworkAccessSheet(domains: model.project.allowedDomains, isLocked: isLocked, onRemove: model.removeDomain, isEmbedded: true)
        case .notifications:
            GuestNotificationsSheet(projectID: model.project.id, scheduler: notifications, isEmbedded: true)
        }
    }

    /// The settings that change what gets built, read fresh from the store.
    private func snapshot() -> ProjectSettingsSnapshot {
        ProjectSettingsSnapshot(build: (try? env.store.load(model.project.id).build) ?? model.project.build,
                                packages: packages?.packages ?? [])
    }

    private func refresh() async {
        model.refreshDomains()
        sdkVersion = ProjectSettingsSummary.sdk((try? env.store.load(model.project.id).build.sdkVersion) ?? model.project.build.sdkVersion)
        scheduledCount = GuestNotificationList.rows(await notifications?.pending(projectID: model.project.id) ?? []).count
        await packages?.refresh()
        if baseline == nil { baseline = snapshot() }
    }
}

/// A navigation stack of its own for a sheet; none when the screen is pushed inside another stack.
struct SheetStack<Content: View>: View {
    let isEmbedded: Bool
    @ViewBuilder let content: Content

    var body: some View {
        if isEmbedded { content } else { NavigationStack { content } }
    }
}
