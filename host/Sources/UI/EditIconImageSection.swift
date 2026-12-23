import AgentKit
import AgentKitUI
import EditRunKit
import SwiftUI

/// The top of the Edit Icon sheet: the icon as it will look, how an image was cropped, and the buttons that choose or
/// remove one.
struct EditIconImageSection: View {
    let appName: String
    let icon: AppIcon
    /// The image the project has now.
    let saved: ProjectIconLoader.Artwork
    let draft: IconImageDraft

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private static let iconSize: CGFloat = 96

    private var artwork: ProjectIconLoader.Artwork {
        switch draft.change {
        case .keep: saved
        case .replace: draft.picked.map { .image($0.icon) } ?? .loading
        case .remove: .symbol
        }
    }

    private var buttonLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
    }

    private var hasImage: Bool { artwork != .symbol }

    var body: some View {
        VStack(spacing: 16) {
            preview
            // One view in both layouts, so a picker that is open survives a text size change.
            buttonLayout { buttons }
            if !notes.isEmpty {
                VStack(spacing: 6) { ForEach(notes) { $0.view } }
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity)
    }

    // MARK: Preview

    private var preview: some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                if let original = draft.picked?.original {
                    CropPreview(image: original)
                    Image(systemName: "arrow.forward").font(.body.weight(.semibold)).foregroundStyle(.tertiary)
                }
                AppIconView(icon: icon, artwork: artwork, size: Self.iconSize)
                    .opacity(draft.isLoading ? 0.4 : 1)
                    .overlay { if draft.isLoading { ProgressView() } }
            }
            Text(verbatim: appName).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Icon preview for \(appName)")
        .accessibilityValue(draft.isLoading ? Text("Loading", comment: "Spoken value of the icon preview while the chosen image loads") : hasImage ? Text("Image") : Text(verbatim: ""))
    }

    // MARK: Notes

    private struct Note: Identifiable {
        let id: String
        let view: AnyView
    }

    private var notes: [Note] {
        guard hasImage else { return [] }
        let crop = draft.picked?.original.map { _ in
            Note(id: "crop", view: AnyView(Text("The image isn't square, so only its center is used.").foregroundStyle(.secondary)))
        }
        let small = draft.picked?.upscaledFrom.map { side in
            Note(id: "small", view: AnyView(
                Label("This image is only \(side) pixels across, so the icon may look blurry. \(String(AppIconImage.side)) pixels or more works best.",
                      systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(WarningLabelStyle())))
        }
        let fallback = Note(id: "fallback", view: AnyView(
            Text("The color and symbol below are used if you remove the image.").foregroundStyle(.secondary)))
        return [crop, small, fallback].compactMap { $0 }
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        AttachmentSourceMenu(maxSelection: 1, onPhotos: { if let photo = $0.first { await draft.choose(photo: photo) } },
                             onFiles: { if let file = $0.first { await draft.choose(file: file) } }) {
            Label("Choose Image", systemImage: "photo")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        if hasImage {
            Button("Remove", role: .destructive) { withAnimation { draft.remove() } }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityLabel("Remove image")
        }
    }
}

/// A picture with everything outside its centre square dimmed.
private struct CropPreview: View {
    let image: CGImage
    private static let bounds = CGSize(width: 128, height: 96)

    private var size: CGSize {
        let scale = min(Self.bounds.width / CGFloat(image.width), Self.bounds.height / CGFloat(image.height))
        return CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    }

    var body: some View {
        let side = min(size.width, size.height)
        let picture = Image(decorative: image, scale: 1).resizable().interpolation(.high)
        picture
            .overlay(.black.opacity(0.55))
            .overlay {
                picture
                    .frame(width: size.width, height: size.height)
                    .mask { Rectangle().frame(width: side, height: side) }
            }
            .overlay { Rectangle().strokeBorder(.white, lineWidth: 1.5).frame(width: side, height: side) }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// An orange symbol in line with secondary text, wrapping together.
private struct WarningLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.foregroundStyle(.orange).accessibilityHidden(true)
            configuration.title.foregroundStyle(.secondary).multilineTextAlignment(.leading)
        }
    }
}
