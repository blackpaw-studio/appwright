import AgentKit
import Foundation

/// Every store-dependent string, in one place. A nil store means "unknown": name both stores. The launch-refusal hints
/// take an audience, because the agent's app check reports them to the model.
public enum StoreCopy {
    public static func storeName(_ store: SigningStore?, audience: TextAudience = .user) -> String {
        store?.displayName ?? LocalizedStringResource("SideStore or AltStore", bundle: .module).string(for: audience)
    }

    public static func shareHint(_ store: SigningStore?) -> String {
        String(localized: "Open it in Files, then Share → \(storeName(store)), or long-press → Open with \(storeName(store)).", bundle: .module)
    }

    public static func openFailed(_ store: SigningStore) -> String {
        switch store {
        case .sideStore: String(localized: "Couldn't open SideStore. Is it installed?", bundle: .module)
        case .altStore: String(localized: "Couldn't open AltStore. Update to the latest AltStore Classic, or import a .p12 file instead.", bundle: .module)
        }
    }

    public static func importLabel(_ option: CertificateImportOption) -> String {
        switch option {
        case .store(let store): String(localized: "Import from \(store.displayName)", bundle: .module)
        case .file: String(localized: "Import .p12 File…", bundle: .module)
        }
    }

    public static func retryHint(_ option: CertificateImportOption) -> String {
        switch option {
        case .store(let store): String(localized: "Tap Import from \(store.displayName) again.", bundle: .module)
        case .file: String(localized: "Choose the .p12 file again.", bundle: .module)
        }
    }

    /// Export action label. Always names the file type, never a store.
    public static let exportLabel = String(localized: "Export IPA…", bundle: .module)

    public static func importCertificateHint(_ store: SigningStore?, audience: TextAudience = .user) -> String {
        LocalizedStringResource("Import one from \(storeName(store, audience: audience)) in Settings.", bundle: .module)
            .string(for: audience)
    }

    /// The pipeline notice's button: starts the detected store's import, or opens the choices.
    public static func noticeImportLabel(_ store: SigningStore?) -> String {
        store.map { importLabel(.store($0)) } ?? String(localized: "Import Certificate…", bundle: .module)
    }

    public static func signatureRejectedHint(_ store: SigningStore?, audience: TextAudience = .user) -> String {
        LocalizedStringResource("The signing certificate was rejected. Import it again from \(storeName(store, audience: audience)).",
                                bundle: .module).string(for: audience)
    }

    /// Names no store: the usual cause is a signer that strips app extensions, whichever installer it is.
    public static let runtimeMissingHint = runtimeMissingHint(for: .user)

    public static func runtimeMissingHint(for audience: TextAudience) -> String {
        LocalizedStringResource("Appwright's runtime extension is missing. Use an installer or signer that keeps app extensions, then reinstall Appwright. Appwright can't run inside LiveContainer.",
                                bundle: .module).string(for: audience)
    }

    public static let exportTitle = String(localized: "Export IPA", bundle: .module)

    public static let exportSummary = String(localized: "An unsigned IPA. Sign and install it with SideStore, AltStore, Sideloadly or a similar tool.", bundle: .module)

    /// "Build 7 · 2 hours ago": which build the sheet will package. `relativeDate` is nil for a snapshot with no date.
    public static func exportBuildLine(number: Int?, relativeDate: String?) -> String {
        let build = number.map { String(localized: "Build \(String($0))", bundle: .module) } ?? String(localized: "Saved build", bundle: .module)
        return relativeDate.map { "\(build) · \($0)" } ?? build
    }

    public static let exportChangedNotice = String(localized: "You've made changes since this build.", bundle: .module)
    public static let exportUnknownNotice = String(localized: "Can't tell if the app has changed since this build.", bundle: .module)
    public static let exportRebuildLabel = String(localized: "Rebuild & Export", bundle: .module)

    /// The secondary button, or the primary one when the build can't be told apart from the project.
    public static func exportBuildButton(number: Int?) -> String {
        number.map { String(localized: "Export Build \(String($0))", bundle: .module) } ?? String(localized: "Export This Build", bundle: .module)
    }

    public static func openInLabel(_ store: SigningStore?) -> String {
        store.map { String(localized: "Open in \($0.displayName)", bundle: .module) } ?? String(localized: "Open in…", bundle: .module)
    }

    public static func exportOpenNote(_ store: SigningStore?) -> String {
        String(localized: "Open it in \(storeName(store)), or save it to Files and open it from there. \(storeName(store)) signs and installs it. The installed app keeps its own data, separate from Appwright, and doesn't get agent screenshots or crash capture.", bundle: .module)
    }

    public static func limitsNote(_ store: SigningStore?) -> String {
        String(localized: "It counts toward your \(storeName(store)) app limits.", bundle: .module)
    }
}
