import Foundation
import AgentKit

public enum ExportError: Error, Equatable, LocalizedError {
    /// No installed build to export.
    case needsBuild
    /// The app has no saved pristine build (it was installed before exports kept one). Building it again makes one.
    case needsRebuild
    /// The executable being exported is not a plain `MH_EXECUTE`. The pristine snapshot should always be one.
    case notStandalone
    /// The bundle carries Swift Testing: a tests build, which is never shipped.
    case includesTests
    /// The signer couldn't embed the project's entitlements.
    case signingFailed
    case failed(String)

    /// One line for the sheet. Never carries a path.
    public var userMessage: String {
        switch self {
        case .needsBuild: RunLinkError.needsBuildMessage
        case .needsRebuild: String(localized: "Build this app again to export it.", bundle: .module)
        case .notStandalone: String(localized: "The saved build isn't a standalone app.", bundle: .module)
        case .includesTests: String(localized: "The saved build includes tests. Build the app again, then export.", bundle: .module)
        case .signingFailed: String(localized: "Couldn't sign the app with its entitlements.", bundle: .module)
        case .failed(let reason): String(localized: "Couldn't export: \(reason)", bundle: .module)
        }
    }

    public var errorDescription: String? { userMessage }
}

/// File names for exports, shared by the exporter and the cache cleanup so both agree on `<name>.ipa`.
public enum ExportName {
    private static let removed = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)

    /// The project name as a safe single path component: no separators, colons or control characters, no leading dots.
    /// Nil when nothing usable is left.
    public static func safe(_ name: String) -> String? {
        var cleaned = String(String.UnicodeScalarView(name.unicodeScalars.filter { !removed.contains($0) }))
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? nil : cleaned
    }

    public static func ipaName(for appName: String) -> String? { safe(appName).map { $0 + ".ipa" } }
}

/// Cached exports live in `Exports/<projectID>/`, so two projects with the same name never share a file and
/// cleaning one project's exports can't touch another's.
public enum ExportCache {
    public static func directory(for projectID: UUID, in root: URL) -> URL {
        root.appendingPathComponent(projectID.uuidString, isDirectory: true)
    }

    /// Deletes the project's cached exports. Used when a project is deleted. A missing folder is fine.
    public static func remove(projectID: UUID, in root: URL, fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: directory(for: projectID, in: root))
    }
}

/// How an export gives the main executable a project's entitlements: `sign` signs the file it is given in place, ad hoc.
public struct ExportSigning: Sendable {
    public typealias Sign = @Sendable (_ copy: URL, _ bundleID: String, _ entitlements: Data) throws -> Void

    /// XML that `EntitlementsPolicy` has already checked.
    let entitlements: Data
    let sign: Sign

    public init(entitlements: Data, sign: @escaping Sign) {
        self.entitlements = entitlements
        self.sign = sign
    }
}

/// Packages an installed build as an `.ipa` without copying it. The source is validated first (no symlinks, no hard
/// links, only plain files and folders, within the size limits), then streamed straight into the archive with the patched
/// plist and the icons added as in-memory entries. Nothing is written beside the source and no path in a guest-owned
/// folder is ever written through, so the original build is untouched by construction. Entitlements are the one thing that
/// changes the executable: a private copy is signed and archived in its place, then removed.
public struct IPAExporter: Sendable {
    /// Where this project's `.ipa` goes (`ExportCache.directory(for:in:)`).
    public let exportsDir: URL
    let fileManager: FileManager
    /// PNG data at a pixel size. Injected because rendering needs the UI layer.
    let icons: @Sendable (Int) throws -> Data
    let usage: [String: String]
    let limits: ZipLimits
    /// Nil exports the executable exactly as it was built.
    let signing: ExportSigning?

    public static let maxPlistBytes = GuestInstaller.maxPlistBytes

    public init(exportsDir: URL, fileManager: FileManager = .default,
                icons: @escaping @Sendable (Int) throws -> Data, usage: [String: String], limits: ZipLimits = .export,
                signing: ExportSigning? = nil) {
        self.exportsDir = exportsDir
        self.fileManager = fileManager
        self.icons = icons
        self.usage = usage
        self.limits = limits
        self.signing = signing
    }

    private static let machOHeaderBytes = 16
    private static let machOExecutable: UInt32 = 2
    private static let machO64Magic: UInt32 = 0xfeedfacf

    /// Throws `ExportError` for everything a person can act on, and `CancellationError` when the task was cancelled.
    /// `projectInfoPlist` is the project's file as the build read it (`SnapshotStamp`).
    public func export(app: URL, appName: String, bundleVersion: String, projectInfoPlist: Data? = nil) throws -> URL {
        do { return try run(app: app, appName: appName, bundleVersion: bundleVersion, projectInfoPlist: projectInfoPlist) }
        catch let error as ExportError { throw error }
        catch let error as CancellationError { throw error }
        catch BundleZipError.notFound { throw ExportError.needsBuild }
        catch let error as BundleZipError { throw ExportError.failed(Self.describe(error)) }
        catch let error as ZipWriter.ZipError { throw ExportError.failed(Self.describe(error)) }
        catch { throw ExportError.failed(error.localizedDescription) }
    }

    private func run(app: URL, appName: String, bundleVersion: String, projectInfoPlist: Data?) throws -> URL {
        // 1. Validate the whole source before reading any of it (a symlinked root is refused here, by lstat).
        let provisional = "Payload/App.app"
        let walked = try BundleZipEntries.entries(of: app, under: provisional, limits: limits)

        // 2. The plist and the executable's header, through no-follow, regular-file, bounded reads.
        // A build writes XML. A binary tree can't be written back without repeating what it shares.
        guard let plistData = ConfinedFile.read(under: app, path: ["Info.plist"], maxBytes: Self.maxPlistBytes),
              !UntrustedPlist.isBinary(plistData),
              let original = UntrustedPlist.dictionary(plistData)
        else { throw ExportError.failed(String(localized: "the app's Info.plist is unreadable", bundle: .module)) }
        guard let executable = original["CFBundleExecutable"] as? String, !executable.contains("/") else {
            throw ExportError.failed(String(localized: "the app's Info.plist has no executable", bundle: .module))
        }
        try Self.requireStandalone(folder: app, executable: executable)
        let testing = TestingEmbed.always.map { "\(provisional)/Frameworks/\($0)" }
        if walked.contains(where: { entry in testing.contains { entry.path == $0 || entry.path.hasPrefix($0 + "/") } }) {
            throw ExportError.includesTests
        }
        let bundleName = ExportName.safe(appName) ?? ExportName.safe(executable) ?? "App"
        let prefix = "Payload/\(bundleName).app"

        // 3. The archive's entries: the walked bundle, its plist replaced, the icons added.
        let patched = ExportPlist.patched(original, displayName: appName, bundleVersion: bundleVersion, usageDescriptions: usage,
                                          project: try projectInfoPlist.map(InfoPlistMerge.parse))
        let patchedData = try PropertyListSerialization.data(fromPropertyList: patched, format: .xml, options: 0)
        var iconEntries: [ZipWriter.Entry] = []
        for icon in ExportIcon.files {
            iconEntries.append(.file("\(prefix)/\(icon.name)", data: try icons(icon.pixels), executable: false))
        }
        let iconPaths = Set(iconEntries.map(\.path))
        let plistPath = "\(prefix)/Info.plist"
        let entries = BundleZipEntries.rebase(walked, from: provisional, to: prefix)
            .filter { !iconPaths.contains($0.path) }
            .map { $0.path == plistPath ? ZipWriter.Entry.file(plistPath, data: patchedData, executable: false) : $0 }
            + iconEntries

        // 4. Write. Only this exporter's own earlier files are cleared; the partial file has a per-write name.
        try fileManager.createDirectory(at: exportsDir, withIntermediateDirectories: true)
        try clearOwnFiles()
        let ipa = exportsDir.appendingPathComponent("\(bundleName).ipa")
        guard let signing else {
            try ZipWriter.write(entries, to: ipa, limits: limits)
            return ipa
        }
        guard let bundleID = original["CFBundleIdentifier"] as? String, !bundleID.isEmpty else {
            throw ExportError.failed(String(localized: "the app's Info.plist has no bundle ID", bundle: .module))
        }
        // The signer can leave its own files beside the one it signs, so the copy gets a folder that goes away whole.
        let folder = exportsDir.appendingPathComponent(Self.signingPrefix + UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: folder) }
        let signed = try signedCopy(of: executable, in: app, bundleID: bundleID, signing: signing, folder: folder)
        let executablePath = "\(prefix)/\(executable)"
        try ZipWriter.write(entries.map { $0.path == executablePath ? .file(executablePath, url: signed, executable: true) : $0 },
                            to: ipa, limits: limits)
        return ipa
    }

    private static let signingPrefix = ".signing-"

    /// A copy of the executable in `folder`, signed. The header is checked again on the copy, because those are the bytes the
    /// signer parses, and once more on what it leaves behind.
    private func signedCopy(of executable: String, in app: URL, bundleID: String, signing: ExportSigning, folder: URL) throws -> URL {
        let name = "App"
        let copy = folder.appendingPathComponent(name)
        try Self.copyPlainFile(app.appendingPathComponent(executable), to: copy, maxBytes: limits.maxFileBytes)
        try Self.requireStandalone(folder: folder, executable: name)
        try Task.checkCancellation()
        try signing.sign(copy, bundleID, signing.entitlements)
        try Self.requireStandalone(folder: folder, executable: name)
        return copy
    }

    /// Copies the bytes of a regular, unlinked file into a new one, by descriptor so that what was checked is what is copied.
    private static func copyPlainFile(_ source: URL, to target: URL, maxBytes: Int) throws {
        let unreadable = BundleZipError.unreadable(source.lastPathComponent)
        let from = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard from >= 0 else { throw unreadable }
        defer { close(from) }
        var info = stat()
        guard fstat(from, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1, info.st_size <= off_t(maxBytes) else {
            throw unreadable
        }
        let to = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o700)
        guard to >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(to) }
        guard fcopyfile(from, to, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Earlier `.ipa` files, abandoned `.ipa.<id>.partial` files and abandoned signing folders in this folder, nothing else. Exports run one at a
    /// time (`ExportSerializer`), so no partial here can belong to a live write.
    private func clearOwnFiles() throws {
        for name in try fileManager.contentsOfDirectory(atPath: exportsDir.path) where Self.isOwnFile(name) {
            try fileManager.removeItem(at: exportsDir.appendingPathComponent(name))
        }
    }

    static func isOwnFile(_ name: String) -> Bool {
        name.hasSuffix(".ipa") || (name.contains(".ipa.") && name.hasSuffix(".partial")) || name.hasPrefix(signingPrefix)
    }

    /// A header read, not a full parse: 64-bit Mach-O magic and file type `MH_EXECUTE`.
    private static func requireStandalone(folder: URL, executable: String) throws {
        guard let header = ConfinedFile.readPrefix(under: folder, path: [executable], count: machOHeaderBytes) else {
            throw ExportError.failed(String(localized: "the app's executable is missing", bundle: .module))
        }
        let words = (0..<4).map { i in
            header.subdata(in: i * 4..<i * 4 + 4).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        }
        guard words[0] == machO64Magic, words[3] == machOExecutable else { throw ExportError.notStandalone }
    }

    private static func describe(_ error: BundleZipError) -> String {
        switch error {
        case .notFound: String(localized: "the app is missing", bundle: .module)
        case .symlink: String(localized: "the app contains a symbolic link", bundle: .module)
        case .hardLink: String(localized: "the app contains a hard-linked file", bundle: .module)
        case .unsupported: String(localized: "the app contains a file that isn't a plain file", bundle: .module)
        case .tooLarge: String(localized: "the app is too large to export", bundle: .module)
        case .unreadable: String(localized: "a file in the app could not be read", bundle: .module)
        }
    }

    private static func describe(_ error: ZipWriter.ZipError) -> String {
        switch error {
        case .tooLarge: String(localized: "the app is too large to export", bundle: .module)
        case .invalidName: String(localized: "the app contains an invalid file name", bundle: .module)
        case .unsupportedSource: String(localized: "the app contains a file that isn't a plain file", bundle: .module)
        case .changedWhileReading: String(localized: "the app changed while it was being exported", bundle: .module)
        }
    }
}
