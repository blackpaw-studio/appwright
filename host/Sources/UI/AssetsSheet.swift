import EditRunKit
import ImageIO
import SwiftUI

/// The project's non-Swift files: name, size and, for images, a thumbnail. Swipe or long-press to delete, behind a
/// confirmation. Add brings in a photo or file. Files the user showed the agent in chat are listed apart: they are
/// not part of the app. Adding and deleting are off while an agent request runs, like every other file change.
struct AssetsSheet: View {
    let assets: [ProjectAsset]
    let directory: URL
    let attachments: [AttachmentRef]
    let attachmentDirectory: URL
    let isLocked: Bool
    let onDelete: (String) -> Void
    let onDeleteAttachment: (String) -> Void
    /// Imports the picked files; returns what went wrong, one line per file, or nil.
    let onAdd: ([AttachmentStager.Staged]) -> String?

    fileprivate enum Deletion: Identifiable {
        case asset(String), attachment(String)
        var id: String {
            switch self { case .asset(let n): "a:\(n)"; case .attachment(let n): "t:\(n)" }
        }
        var name: String {
            switch self { case .asset(let n), .attachment(let n): n }
        }
    }

    @State private var deletion: Deletion?
    @State private var addProblem: String?
    @State private var stager = AttachmentStager(
        directory: FileManager.default.temporaryDirectory.appendingPathComponent("asset-staging/\(UUID().uuidString)"))

    private var totalBytes: Int { assets.reduce(0) { $0 + $1.bytes } }
    private var attachmentBytes: Int { attachments.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        NavigationStack {
            List {
                if !assets.isEmpty { assetsSection }
                if !attachments.isEmpty { attachmentsSection }
            }
            .overlay {
                if assets.isEmpty && attachments.isEmpty {
                    ContentUnavailableView("No Assets", systemImage: "photo.on.rectangle",
                                           description: Text("Add images, data and other files, or let the agent add them."))
                }
            }
            .navigationTitle("Assets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton() }
                ToolbarItem(placement: .primaryAction) {
                    AttachmentSourceMenu(maxSelection: 10, onPhotos: { add(await stager.stage(photos: $0, firstNumber: 1)) },
                                         onFiles: { add(await stager.stage(files: $0)) }) {
                        Label("Add", systemImage: "plus")
                    }
                    .disabled(isLocked)
                }
            }
            .confirmationDialog("Delete \(deletion?.name ?? "")?", isPresented: isConfirmingDelete,
                                titleVisibility: .visible, presenting: deletion) { item in
                Button(item.isAttachment ? "Delete Attachment" : "Delete Asset", role: .destructive) {
                    guard !isLocked else { return }
                    switch item {
                    case .asset(let name): onDelete(name)
                    case .attachment(let name): onDeleteAttachment(name)
                    }
                }
            } message: { _ in
                Text("This can't be undone.")
            }
            .alert("Couldn't add everything", isPresented: Binding(get: { addProblem != nil },
                                                                   set: { if !$0 { addProblem = nil } })) {
                Button("OK") {}
            } message: {
                Text(addProblem ?? "")
            }
        }
    }

    private var assetsSection: some View {
        Section {
            ForEach(assets, id: \.name) { asset in
                AssetRow(name: asset.name, kind: asset.kind, bytes: asset.bytes,
                         url: directory.appendingPathComponent(asset.name))
                    .deletable(isLocked: isLocked) { deletion = .asset(asset.name) }
            }
        } header: {
            Text("In the app")
        } footer: {
            Text("\(Self.count(assets.count)), \(AssetSize.label(totalBytes)). "
                 + "They are copied into the app, so its code can load them with Bundle.main.")
        }
    }

    private var attachmentsSection: some View {
        Section {
            ForEach(attachments, id: \.name) { file in
                AssetRow(name: file.name, kind: file.kind, bytes: file.bytes,
                         url: attachmentDirectory.appendingPathComponent(file.name))
                    .deletable(isLocked: isLocked) { deletion = .attachment(file.name) }
            }
        } header: {
            Text("Attached in chat")
        } footer: {
            Text("\(Self.count(attachments.count)), \(AssetSize.label(attachmentBytes)). "
                 + "Only the agent sees these. Ask it to add one to the app to use it there.")
        }
    }

    private func add(_ staged: [AttachmentStager.Staged]) {
        addProblem = onAdd(staged)
    }

    private static func count(_ n: Int) -> String { n == 1 ? "1 file" : "\(n) files" }

    private var isConfirmingDelete: Binding<Bool> {
        Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } })
    }
}

private extension AssetsSheet.Deletion {
    var isAttachment: Bool { if case .attachment = self { true } else { false } }
}

private extension View {
    /// Swipe and long-press delete, both off while the agent works.
    func deletable(isLocked: Bool, _ action: @escaping () -> Void) -> some View {
        swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive, action: action).disabled(isLocked)
        }
        .contextMenu {
            Button("Delete", systemImage: "trash", role: .destructive, action: action).disabled(isLocked)
        }
    }
}

private struct AssetRow: View {
    let name: String
    let kind: AssetKind
    let bytes: Int
    let url: URL

    var body: some View {
        HStack(spacing: 12) {
            AssetThumbnail(kind: kind, url: url, bytes: bytes)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body).lineLimit(1).truncationMode(.middle)
                Text("\(AssetSize.label(bytes)) · \(Self.kindLabel(kind))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func kindLabel(_ kind: AssetKind) -> String {
        switch kind {
        case .image: "Image"
        case .text: "Text"
        case .audio: "Audio"
        case .video: "Video"
        case .font: "Font"
        case .pdf: "PDF"
        case .model: "Core ML model"
        }
    }
}

/// 44 pt tile: a real thumbnail for images, a symbol for everything else.
struct AssetThumbnail: View {
    static let side: CGFloat = 44

    let kind: AssetKind
    let url: URL
    let bytes: Int
    @State private var image: CGImage?

    init(kind: AssetKind, url: URL, bytes: Int) { self.kind = kind; self.url = url; self.bytes = bytes }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary)
            if let image {
                Image(decorative: image, scale: UITraitCollection.current.displayScale)
                    .resizable().scaledToFill()
            } else {
                Image(systemName: Self.symbol(kind)).font(.title3).foregroundStyle(.secondary)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
        .task(id: AssetThumbnails.key(for: url, bytes: bytes)) {
            guard kind.isImage else { return }
            image = await AssetThumbnails.shared.thumbnail(for: url, bytes: bytes)
        }
    }

    static func symbol(_ kind: AssetKind) -> String {
        switch kind {
        case .image: "photo"
        case .text: "doc.text"
        case .audio: "waveform"
        case .video: "film"
        case .font: "textformat"
        case .pdf: "doc.richtext"
        case .model: "cube"
        }
    }
}

/// Thumbnails made with ImageIO off the main thread, cached per file name, size and modification date so a replaced
/// file isn't shown stale.
actor AssetThumbnails {
    static let shared = AssetThumbnails()
    private var cache: [String: CGImage] = [:]

    static func key(for url: URL, bytes: Int) -> String {
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.lastPathComponent)|\(bytes)|\(modified)"
    }

    func thumbnail(for url: URL, bytes: Int) async -> CGImage? {
        let key = Self.key(for: url, bytes: bytes)
        if let hit = cache[key] { return hit }
        let made = await Task.detached(priority: .utility) { Self.render(url) }.value
        if let made { cache[key] = made }
        return made
    }

    private static func render(_ url: URL) -> CGImage? {
        let scale = max(UITraitCollection.current.displayScale, 2)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: AssetThumbnail.side * scale,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
