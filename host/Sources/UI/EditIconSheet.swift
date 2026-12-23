import AgentKit
import AgentKitUI
import EditRunKit
import SwiftUI
import UIKit
import os

/// Picks an app's SF Symbol and tint, or an image that replaces them, with a live preview. Saving hands the choices
/// back; the caller persists them.
struct EditIconSheet: View {
    let appName: String
    let projectID: UUID
    let icons: ProjectIconLoader
    /// Screenshot scenes only: an image to start with, as if it had just been chosen.
    let pickedImage: Data?
    let onSave: (AppIcon, IconImageChange) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var image = IconImageDraft()
    @State private var draft: AppIcon
    @State private var query = ""

    init(appName: String, icon: AppIcon, projectID: UUID, icons: ProjectIconLoader, pickedImage: Data? = nil,
         onSave: @escaping (AppIcon, IconImageChange) -> Void) {
        self.appName = appName
        self.projectID = projectID
        self.icons = icons
        self.pickedImage = pickedImage
        self.onSave = onSave
        _draft = State(initialValue: icon)
    }

    private let symbolColumns = [GridItem(.adaptive(minimum: 52, maximum: 64), spacing: 10)]
    private let tintColumns = [GridItem(.adaptive(minimum: 44, maximum: 52), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    EditIconImageSection(appName: appName, icon: draft, saved: icons.artwork(for: projectID), draft: image)
                    tintPalette
                    symbolGrid
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle("Edit Icon")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search symbols")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(draft, image.change); dismiss() }.fontWeight(.semibold).disabled(image.isLoading)
                }
            }
            .task { Self.logUnknownSymbols() }
            .task { if let pickedImage { await image.choose { pickedImage } } }
            .environment(\.attachmentFileImporter, .copying)
            .alert("Can't Use This Image", isPresented: isShowingImageError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(image.errorMessage ?? "") // l10n: IconImageDraft.errorMessage
            }
        }
    }

    private var isShowingImageError: Binding<Bool> {
        Binding(get: { image.errorMessage != nil }, set: { if !$0 { image.errorMessage = nil } })
    }

    private var tintPalette: some View {
        LazyVGrid(columns: tintColumns, spacing: 12) {
            ForEach(AppTint.allCases, id: \.self) { tint in
                Button { draft.tint = tint } label: {
                    Circle().fill(tint.color.gradient)
                        .frame(width: 34, height: 34)
                        .overlay {
                            if draft.tint == tint {
                                Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(tint.glyphColor)
                            }
                        }
                        .padding(3)
                        .overlay { Circle().strokeBorder(draft.tint == tint ? Color.primary : .clear, lineWidth: 2) }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tint.displayName)  // l10n: AppTint.displayName
                .accessibilityAddTraits(draft.tint == tint ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var symbolGrid: some View {
        let symbols = AppSymbolCatalog.search(query)
        if symbols.isEmpty {
            ContentUnavailableView.search(text: query).frame(maxWidth: .infinity)
        } else {
            LazyVGrid(columns: symbolColumns, spacing: 10) {
                ForEach(symbols, id: \.self) { symbol in
                    Button { draft.symbol = symbol } label: {
                        Image(systemName: symbol)
                            .font(.title3)
                            .frame(width: 52, height: 52)
                            .foregroundStyle(draft.symbol == symbol ? draft.tint.glyphColor : Color.primary)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(draft.symbol == symbol ? AnyShapeStyle(draft.tint.color.gradient)
                                                                 : AnyShapeStyle(Color(.secondarySystemFill)))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: symbol.replacingOccurrences(of: ".", with: " ")))
                    .accessibilityAddTraits(draft.symbol == symbol ? .isSelected : [])
                }
            }
        }
    }

    /// DEBUG only: the catalog is checked against `NSImage` on macOS in unit tests; this is the same check on iOS.
    private static func logUnknownSymbols() {
        #if DEBUG
        let unknown = AppSymbolCatalog.curated.filter { UIImage(systemName: $0) == nil }
        if !unknown.isEmpty {
            Logger(subsystem: "studio.blackpaw.appwright", category: "icons")
                .error("\(unknown.count) curated symbols unknown to this OS: \(unknown.joined(separator: ", "))")
        }
        #endif
    }
}
