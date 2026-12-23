import EditRunKit
import SwiftUI

/// The orientations the app supports on one device: iOS's own choice, or a list with at least one in it.
struct OrientationsView: View {
    let model: InfoEntitlementsModel
    let device: OrientationDevice
    let isLocked: Bool

    var body: some View {
        Form {
            if case .ready(let document) = model.info {
                let chosen = document.orientations(for: device)
                Section {
                    Toggle(isOn: Binding(get: { chosen == nil }, set: setDefault)) {
                        if device == .pad, followsPhone(document) { Text("Same as iPhone") } else { Text("Default") }
                    }
                } footer: {
                    Text("Turn this off to choose the orientations yourself.")
                }
                if let chosen {
                    Section {
                        ForEach(AppOrientation.allCases, id: \.self) { orientation in
                            Toggle(isOn: Binding(get: { chosen.contains(orientation) }, set: { set(orientation, $0, in: chosen) })) {
                                Text(orientation.title) // l10n: AppOrientation
                            }
                            // An app has to support at least one.
                            .disabled(chosen == [orientation])
                        }
                    }
                }
            }
        }
        .disabled(isLocked)
        .navigationTitle(Text(device.title)) // l10n: LocalizedStringResource
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Whether iPad has, or would have without its own list, the iPhone's.
    private func followsPhone(_ document: InfoPlistDocument) -> Bool {
        document.settingOrientations(nil, for: .pad).padFollowsPhone
    }

    private func setDefault(_ isDefault: Bool) {
        // What new Xcode projects start with.
        let start = device == .pad ? Set(AppOrientation.allCases) : [.portrait, .landscapeLeft, .landscapeRight]
        withAnimation { _ = model.editInfo { $0.settingOrientations(isDefault ? nil : start, for: device) } }
    }

    private func set(_ orientation: AppOrientation, _ isOn: Bool, in chosen: [AppOrientation]) {
        let next = isOn ? Set(chosen).union([orientation]) : Set(chosen).subtracting([orientation])
        guard !next.isEmpty else { return }
        model.editInfo { $0.settingOrientations(next, for: device) }
    }

    /// The row's value on the screen before this one.
    static func summary(_ document: InfoPlistDocument, _ device: OrientationDevice) -> String {
        guard let chosen = document.orientations(for: device).map(Set.init) else {
            return device == .pad && document.padFollowsPhone ? String(localized: "Same as iPhone") : String(localized: "Default")
        }
        if chosen.count == 1, let only = chosen.first { return only.title }
        if chosen.count == AppOrientation.allCases.count { return String(localized: "All", comment: "All screen orientations") }
        if chosen == [.landscapeLeft, .landscapeRight] { return String(localized: "Landscape", comment: "Both landscape screen orientations") }
        return String(localized: "\(chosen.count) of \(AppOrientation.allCases.count)", comment: "How many screen orientations are on")
    }
}

extension OrientationDevice {
    var title: LocalizedStringResource {
        switch self {
        case .phone: "iPhone"
        case .pad: "iPad"
        }
    }
}
