import AgentKit
import EditRunKit
import Security
import UIKit

/// The embedded LiveContainer runtime (vendor/LiveContainer): ZSign signing in-process and the guest in our
/// LiveProcess extension, hosted with LiveContainer's AppSceneViewController (via ODSGuestHostViewController).
/// Never logs the certificate.
@MainActor
final class LCRuntimeBridge: GuestRuntime {
    private var host: ODSGuestHostViewController?
    /// Static because what it guards is: ZSign's log is one global in this process, whoever is signing.
    nonisolated private static let signingLock = SigningLock()

    var extensionBundleId: String? { LCUtils.liveProcessBundleIdentifier() }
    var isRunning: Bool { host?.isRunning ?? false }
    /// The simulator signs ad hoc, so it needs none.
    var requiresCertificate: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        true
        #endif
    }
    var kind: GuestLaunchRecord.Runtime { .embedded }

    /// `getCertTeamId` answers nil for every failure, so the cause is recovered here: ZSign's `ZSigner` class exists
    /// only once LiveContainer's dlopen of ZSign.dylib succeeded; Security is asked about the password only after
    /// the signer failed (it can't open SideStore's MAC-less exports, so it never decides success).
    nonisolated func readSigner(_ certificate: ImportedCertificate) -> SignerRead {
        if let teamId = LCUtils.getCertTeamId(withKeyData: certificate.p12, password: certificate.password) {
            return .teamId(teamId)
        }
        guard NSClassFromString("ZSigner") != nil else { return .signerUnavailable }
        var items: CFArray?
        let status = SecPKCS12Import(certificate.p12 as CFData,
                                     [kSecImportExportPassphrase as String: certificate.password] as CFDictionary, &items)
        return status == errSecAuthFailed ? .wrongPassword : .unreadable
    }

    func sign(_ guest: InstalledGuest, force: Bool) async -> GuestSignOutcome {
        await Self.signingLock.withLock { await signLocked(guest, force: force) }
    }

    /// Signs an export's private copy of an executable in place, ad hoc, with `entitlements` embedded. Blocks while a Run
    /// is signing, so call it off the main thread.
    nonisolated static func signForExport(_ copy: URL, bundleID: String, entitlements: Data) throws {
        let isSigned = signingLock.withLockBlocking {
            ODSLCRuntime.adhocSign(atPath: copy.path, bundleId: bundleID, entitlements: entitlements)
        }
        guard isSigned else { throw ExportError.signingFailed }
    }

    private func signLocked(_ guest: InstalledGuest, force: Bool) async -> GuestSignOutcome {
        let clock = ContinuousClock()
        let start = clock.now
        guard let info = LCAppInfo(bundlePath: guest.appURL.path) else {
            return GuestSignOutcome(error: "LCAppInfo could not open \(guest.folderName)", signMilliseconds: 0,
                                    signatureValid: false, verifyMilliseconds: 0)
        }
        let error: String? = await withCheckedContinuation { continuation in
            info.patchExecAndSignIfNeed(completionHandler: { success, message in
                continuation.resume(returning: success ? nil : (message ?? "signing failed"))
            }, progressHandler: { _ in }, forceSign: force)
        }
        #if targetEnvironment(simulator)
        // Without a certificate LiveContainer only patches the executable, which breaks the linker's ad hoc signature.
        // The simulator accepts any ad hoc one, and has no certificate chain for `checkCodeSignature` to judge.
        let executable = Self.executablePath(of: guest)
        let isSigned = error == nil && ODSLCRuntime.adhocSign(
            atPath: executable, bundleId: (executable as NSString).lastPathComponent, entitlements: Data())
        let adhoc = error ?? (isSigned ? nil : "ad hoc signing failed")
        return GuestSignOutcome(error: adhoc, signMilliseconds: Self.ms(start.duration(to: clock.now)),
                                signatureValid: adhoc == nil, verifyMilliseconds: 0)
        #else
        let signed = clock.now
        let valid = ODSLCRuntime.checkCodeSignature(atPath: Self.executablePath(of: guest))
        return GuestSignOutcome(error: error, signMilliseconds: Self.ms(start.duration(to: signed)),
                                signatureValid: valid, verifyMilliseconds: Self.ms(signed.duration(to: clock.now)))
        #endif
    }

    func launch(_ spec: GuestLaunchSpec, onEvent: @escaping @MainActor (GuestEvent) -> Void) -> UIViewController {
        host?.killNow()
        let controller = ODSGuestHostViewController(
            folderName: spec.guest.folderName, dataUUID: spec.guest.dataUUID, runId: spec.runId,
            shotAtMs: spec.shotAtMs.map { NSNumber(value: $0) },
            agentCheck: spec.agentCheck != nil,
            agentAccessibility: spec.agentAccessibility,
            testRun: spec.testRun != nil,
            testFilter: spec.testRun?.filter,
            onStart: { pid in onEvent(.started(pid: pid)) },
            onFirstScene: { onEvent(.firstScene) },
            onError: { message in onEvent(.failed(message)) },
            onExit: { onEvent(.exited) })
        host = controller
        return controller
    }

    func stop() { host?.terminate() }
    func kill() { host?.killNow() }
    func terminate(_ controller: UIViewController) { (controller as? ODSGuestHostViewController)?.terminate() }

    private static func executablePath(of guest: InstalledGuest) -> String {
        let info = NSDictionary(contentsOf: guest.appURL.appendingPathComponent("Info.plist"))
        let name = info?["CFBundleExecutable"] as? String ?? guest.appURL.deletingPathExtension().lastPathComponent
        return guest.appURL.appendingPathComponent(name).path
    }

    private static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
