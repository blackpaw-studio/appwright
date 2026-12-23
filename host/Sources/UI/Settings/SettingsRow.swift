import AgentKit
import EditRunKit
import SwiftUI

/// One Settings row: an icon tile, a title and a short status. Stacks the status under the title at accessibility
/// sizes through `StackingLabeledContentStyle`.
struct SettingsRow: View {
    let icon: SettingsIcon
    private let title: Text
    private let status: RowStatus?
    /// A plain value instead of a status (the Model row, the version).
    private let value: String?

    init(icon: SettingsIcon, title: LocalizedStringResource, status: RowStatus? = nil, value: String? = nil) {
        self.init(icon: icon, text: Text(title), status: status, value: value) // l10n: LocalizedStringResource
    }

    /// A title that is data (a provider's or server's name), shown as given.
    init(icon: SettingsIcon, verbatimTitle: String, status: RowStatus? = nil, value: String? = nil) {
        self.init(icon: icon, text: Text(verbatim: verbatimTitle), status: status, value: value)
    }

    private init(icon: SettingsIcon, text: Text, status: RowStatus?, value: String?) {
        self.icon = icon
        title = text
        self.status = status
        self.value = value
    }

    var body: some View {
        LabeledContent {
            if let status {
                RowStatusView(status: status)
            } else if let value {
                Text(value) // l10n: the caller's model or summary
            }
        } label: {
            Label { title } icon: { SettingsIconTile(icon: icon) }
        }
    }
}

/// A status as text, with its icon or spinner. Colour never stands alone: critical and warning always carry a symbol.
struct RowStatusView: View {
    let status: RowStatus

    var body: some View {
        HStack(spacing: 6) {
            if status.isBusy { ProgressView() }
            if let symbol = status.symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(status.text) // l10n: RowStatus
        }
        .foregroundStyle(tint)
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch status.tone {
        case .secondary: .secondary
        case .critical: .red
        case .warning: .orange
        }
    }
}

/// `LabeledContent` that puts its value under its label at accessibility text sizes, so nothing truncates or clips.
/// Applied once at each Settings form's root.
struct StackingLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        Stacking(configuration: configuration)
    }

    private struct Stacking: View {
        let configuration: LabeledContentStyleConfiguration
        @Environment(\.dynamicTypeSize) private var size

        var body: some View {
            if size.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    configuration.label
                    configuration.content.foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LabeledContent { configuration.content } label: { configuration.label }
                    .labeledContentStyle(.automatic)
            }
        }
    }
}

/// `Label` with its icon above its title at accessibility text sizes, so the title gets the row's full width instead
/// of breaking mid-word beside a large icon.
struct StackingLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Stacking(configuration: configuration)
    }

    private struct Stacking: View {
        let configuration: LabelStyleConfiguration
        @Environment(\.dynamicTypeSize) private var size

        var body: some View {
            if size.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    configuration.icon
                    configuration.title
                }
            } else {
                Label(configuration).labelStyle(.automatic) // l10n: LabelStyleConfiguration
            }
        }
    }
}

extension View {
    /// The accessibility-size layout every Settings screen shares: values stack under their labels, icons over titles.
    func settingsAccessibilityLayout() -> some View {
        labeledContentStyle(StackingLabeledContentStyle()).labelStyle(StackingLabelStyle())
    }
}
