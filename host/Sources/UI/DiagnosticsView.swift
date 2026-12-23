import AgentKit
import EditRunKit
import SwiftUI

/// Collapsible issue list docked under the editor. Tapping a row jumps to it.
struct DiagnosticsView: View {
    let diagnostics: [Diagnostic]
    let failureMessage: String?
    let onSelect: (Diagnostic) -> Void
    @Binding var isExpanded: Bool

    static let maxListHeight: CGFloat = 220

    var body: some View {
        VStack(spacing: 0) {
            header
            if isExpanded {
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let failureMessage, diagnostics.isEmpty {
                            FailureRow(message: failureMessage)
                        }
                        ForEach(Array(diagnostics.enumerated()), id: \.offset) { index, diagnostic in
                            if index > 0 { Divider().padding(.leading, 44) }
                            DiagnosticRow(diagnostic: diagnostic) { onSelect(diagnostic) }
                        }
                    }
                }
                .frame(maxHeight: Self.maxListHeight)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var header: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 14) {
                Text("Issues").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                SeverityCount(severity: .error, count: count(.error) + (failureMessage != nil && diagnostics.isEmpty ? 1 : 0))
                SeverityCount(severity: .warning, count: count(.warning))
                Spacer()
                Image(systemName: "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel(isExpanded ? "Hide issues" : "Show issues")
    }

    private func count(_ severity: Diagnostic.Severity) -> Int {
        diagnostics.filter { $0.severity == severity }.count
    }
}

private struct SeverityCount: View {
    let severity: Diagnostic.Severity
    let count: Int

    private var spokenCount: LocalizedStringKey {
        switch severity {
        case .error: "\(count) errors"
        case .warning: "\(count) warnings"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: severity.symbol)
                .foregroundStyle(count == 0 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(severity.color))
            Text(verbatim: "\(count)")
                .foregroundStyle(count == 0 ? .tertiary : .secondary)
        }
        .font(.subheadline.monospacedDigit())
            .accessibilityLabel(spokenCount) // l10n: LocalizedStringKey
    }
}

/// One compiler error or warning with its place; tapping it goes there. Also the rows of the preview pane's error list.
struct DiagnosticRow: View {
    let diagnostic: Diagnostic
    let action: () -> Void

    static let iconWidth: CGFloat = 20
    static let iconGap: CGFloat = 12
    static let margin: CGFloat = 16

    @ScaledMetric(relativeTo: .body) private var iconWidth = Self.iconWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: Self.iconGap) {
                Image(systemName: diagnostic.severity.symbol)
                    .foregroundStyle(diagnostic.severity.color)
                    .font(.body)
                    .frame(width: iconWidth)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: diagnostic.message)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                        .multilineTextAlignment(.leading)
                    Text(location) // l10n: String
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Self.margin)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(diagnostic.file == nil)
        .accessibilityLabel(spokenLabel) // l10n: String
        .accessibilityHint(diagnostic.file == nil ? "" : "Shows the line in the editor")
    }

    private var spokenLabel: String {
        let message = diagnostic.message
        guard let file = diagnostic.file else {
            return diagnostic.severity == .error ? String(localized: "Error: \(message)") : String(localized: "Warning: \(message)")
        }
        let line = String(diagnostic.line)
        return diagnostic.severity == .error ? String(localized: "Error: \(message), \(file), line \(line)")
            : String(localized: "Warning: \(message), \(file), line \(line)")
    }

    private var location: String {
        guard let file = diagnostic.file else { return String(localized: "line \(String(diagnostic.line))") }
        return "\(file):\(diagnostic.line):\(diagnostic.column)"
    }
}

private struct FailureRow: View {
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: Diagnostic.Severity.error.symbol).foregroundStyle(.red).frame(width: 20)
            Text(verbatim: message).font(.subheadline)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

extension Diagnostic.Severity {
    var symbol: String {
        switch self {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .error: .red
        case .warning: .orange
        }
    }
}
