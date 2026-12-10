import EditRunKit
import SwiftUI
import UniformTypeIdentifiers

/// A password prompt a screenshot scene opens as if a file had just been chosen.
struct P12PromptDemo: Equatable {
    var fileName: String
    var error: String?
}

/// What the Signing & Runtime screen and its root row show. A value, so screenshot scenes can state each case
/// without a real certificate, extension or store.
struct SigningRuntimeSnapshot: Equatable {
    var hasCertificate: Bool
    var teamId: String?
    var isRuntimeInstalled: Bool
    var isImporting = false
    var importMessage: String?
    /// The store that installed Appwright, when known: it is listed first and named in the copy.
    var installingStore: SigningStore?
    var demoPrompt: P12PromptDemo?
    /// Screenshots of the iOS SDK row start scrolled to the end, where the row is.
    var demoScrollsToEnd = false

    var status: RowStatus { .signing(hasCertificate: hasCertificate, isRuntimeInstalled: isRuntimeInstalled) }
    var importOptions: [CertificateImportOption] { StoreDetector.importOptions(detected: installingStore) }
}

extension RuntimeServices {
    var signingSnapshot: SigningRuntimeSnapshot {
        SigningRuntimeSnapshot(hasCertificate: hasCertificate, teamId: teamId, isRuntimeInstalled: runtime.extensionBundleId != nil,
                               isImporting: isImporting, importMessage: importMessage, installingStore: installingStore)
    }
}

/// A chosen .p12 held only while its password is asked for. The bytes live in view state and are dropped on
/// success, cancel and dismiss; the file is never copied into the app container.
struct PendingP12: Identifiable {
    let id = UUID()
    let name: String
    let data: Data
}

/// Settings → Signing & Runtime: the signing certificate (imported from SideStore, AltStore or a .p12 file) and
/// whether the guest runtime (the LiveProcess extension) is installed.
struct SigningRuntimeView: View {
    let snapshot: SigningRuntimeSnapshot
    let onImportStore: (SigningStore) -> Void
    /// Imports the chosen file; returns the failure to show next to the password field, nil on success.
    let onImportFile: (Data, String) async -> String?

    @Environment(SDKSetupModel.self) private var sdk
    @State private var isPickingFile = false
    @State private var pending: PendingP12?
    @State private var promptError: String?
    @State private var fileError: String?

    init(snapshot: SigningRuntimeSnapshot, onImportStore: @escaping (SigningStore) -> Void,
         onImportFile: @escaping (Data, String) async -> String?) {
        self.snapshot = snapshot
        self.onImportStore = onImportStore
        self.onImportFile = onImportFile
        _pending = State(initialValue: snapshot.demoPrompt.map { PendingP12(name: $0.fileName, data: Data()) })
        _promptError = State(initialValue: snapshot.demoPrompt?.error)
    }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                signingSection
                runtimeSection
                sdkSection
            }
            .task {
                guard snapshot.demoScrollsToEnd else { return }
                // A Form lays out lazily: let the rows above settle, or the scroll lands short at large text sizes.
                try? await Task.sleep(for: .milliseconds(500))
                proxy.scrollTo(Self.sdkRowID, anchor: .center)
            }
        }
        .settingsAccessibilityLayout()
        .navigationTitle("Signing & Runtime")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.pkcs12], onCompletion: fileChosen)
        .sheet(item: $pending, onDismiss: { promptError = nil }) { file in
            P12PasswordSheet(fileName: file.name, initialError: promptError) { password in
                let failure = await onImportFile(file.data, password)
                if failure == nil { pending = nil }
                return failure
            }
        }
    }

    private var signingSection: some View {
        Section {
            LabeledContent("Team ID") {
                Text(teamText).foregroundStyle(snapshot.hasCertificate ? Color.primary : .secondary)
            }
            if let store = snapshot.installingStore {
                LabeledContent("Installed with", value: store.displayName)
            }
            ForEach(snapshot.importOptions, id: \.self) { option in
                Button { start(option) } label: {
                    HStack {
                        Text(StoreCopy.importLabel(option))
                        if snapshot.isImporting {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(snapshot.isImporting)
            }
            if let message = fileError ?? snapshot.importMessage {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Signing")
        } footer: {
            Text("Run signs your app with the certificate you import. It stays in this device's Keychain and is never shared. "
                 + "AltStore PAL can't install Appwright: install AltStore Classic from PAL, then Appwright from Classic.")
        }
    }

    @ViewBuilder private var runtimeSection: some View {
        if snapshot.isRuntimeInstalled {
            Section("Runtime") {
                LabeledContent("App runtime") {
                    Label { Text("Installed") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        .labelStyle(.titleAndIcon)
                }
            }
        } else {
            Section {
                LabeledContent("App runtime") {
                    Label { Text("Missing") } icon: { Image(systemName: "xmark.octagon.fill").foregroundStyle(.red) }
                        .labelStyle(.titleAndIcon)
                }
            } header: {
                Text("Runtime")
            } footer: {
                Text("\(StoreCopy.reinstallHint(snapshot.installingStore)) to add the app runtime.")
            }
        }
    }

    private static let sdkRowID = "sdk"

    private var sdkSection: some View {
        Section {
            NavigationLink(value: SettingsDestination.iosSDK) {
                SettingsRow(icon: .iosSDK, title: "iOS SDK", status: sdk.rowStatus)
            }
            .id(Self.sdkRowID)
        } header: {
            Text("Building")
        } footer: {
            Text("Appwright builds your apps with Apple's iOS SDK, which you get from Apple with your Apple ID.")
        }
    }

    private var teamText: String {
        guard snapshot.hasCertificate else { return "Not imported" }
        return snapshot.teamId ?? "Imported"
    }

    private func start(_ option: CertificateImportOption) {
        fileError = nil
        switch option {
        case .store(let store): onImportStore(store)
        case .file: isPickingFile = true
        }
    }

    /// Reads the chosen file under its security scope, capped before it is loaded, then asks for the password.
    private func fileChosen(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        do {
            pending = PendingP12(name: url.lastPathComponent, data: try P12FileReader.read(url))
            fileError = nil
        } catch let rejection as CertificateImportRejection {
            fileError = rejection.localizedDescription
        } catch {
            fileError = "Couldn't read that file."
        }
    }
}
