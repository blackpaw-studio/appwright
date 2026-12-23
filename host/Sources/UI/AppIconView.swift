import AgentKit
import EditRunKit
import SwiftUI

extension AppTint {
    /// System colours, so each adapts to light and dark mode.
    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .mint: .mint
        case .teal: .teal
        case .cyan: .cyan
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .brown: .brown
        }
    }

    /// White on most tints; the light ones (yellow, mint, cyan) get a dark glyph for contrast.
    var glyphColor: Color {
        switch self {
        case .yellow, .mint, .cyan: Color.black.opacity(0.72)
        default: .white
        }
    }

    var displayName: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .mint: String(localized: "Mint", comment: "Color name")
        case .teal: String(localized: "Teal")
        case .cyan: String(localized: "Cyan")
        case .blue: String(localized: "Blue")
        case .indigo: String(localized: "Indigo")
        case .purple: String(localized: "Purple")
        case .pink: String(localized: "Pink")
        case .brown: String(localized: "Brown")
        }
    }
}

/// The icon's artwork edge to edge: its SF Symbol on its tint, square and opaque. iOS applies its own mask to
/// full-bleed art (a Home Screen icon), so this is what gets exported; `AppIconView` rounds it for in-app use.
struct AppIconArt: View {
    let icon: AppIcon
    let size: CGFloat

    var body: some View {
        Rectangle()
            .fill(icon.tint.color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: icon.symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(icon.tint.glyphColor)
            }
    }
}

/// The app's icon in the rounded square iOS uses for app icons: its image when it has one, otherwise its SF Symbol on
/// its tint.
struct AppIconView: View {
    let icon: AppIcon
    var artwork: ProjectIconLoader.Artwork = .symbol
    var size: CGFloat = 64

    var body: some View {
        art
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
                    .strokeBorder(border, lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var art: some View {
        switch artwork {
        case .symbol: AppIconArt(icon: icon, size: size)
        // Not the symbol: it would flash before the image on every first look at the grid.
        case .loading: Rectangle().fill(Color(.secondarySystemFill)).frame(width: size, height: size)
        case .image(let image):
            Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: size, height: size)
        }
    }

    /// An image can be any colour, so its edge has to show on a white and on a black background.
    private var border: Color { artwork == .symbol ? .black.opacity(0.08) : Color(.separator) }
}

/// A project's icon as it is stored now, updated when its image file changes.
struct ProjectIconView: View {
    let icons: ProjectIconLoader
    let projectID: UUID
    let icon: AppIcon
    var size: CGFloat = 64

    var body: some View {
        AppIconView(icon: icon, artwork: icons.artwork(for: projectID), size: size)
            .onAppear { icons.refresh(projectID) }
    }
}
