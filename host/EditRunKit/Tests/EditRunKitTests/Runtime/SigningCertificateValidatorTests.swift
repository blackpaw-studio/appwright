import Testing
import Foundation
@testable import EditRunKit

/// Device run 1 rejected SideStore's real export. Its p12 has no MAC and no encryption (see the fixture), which
/// Security's SecPKCS12Import can't decode but LiveContainer's ZSign/OpenSSL reader opens. The validator must
/// accept whatever that reader accepts, because the same reader signs later.
@Suite struct SigningCertificateValidatorTests {
    final class MemoryStore: CertificateStore {
        var current: ImportedCertificate?
        func save(_ certificate: ImportedCertificate) throws { current = certificate }
    }

    /// Stands in for LiveContainer's `getCertTeamIdWithKeyData`: reads the fixture's team ID only when handed
    /// the fixture's exact bytes and password.
    static func signerReader(_ certificate: ImportedCertificate) -> String? {
        certificate.p12 == SideStoreCertificateFixture.p12 && certificate.password == SideStoreCertificateFixture.password
            ? SideStoreCertificateFixture.teamId : nil
    }

    @MainActor @Test func sideStoreExportIsImported() async {
        let store = MemoryStore()
        let validator = SigningCertificateValidator(readTeamId: Self.signerReader)
        let coordinator = CertificateImportCoordinator(gate: CertificateImportGate(store: store),
                                                       validate: { validator.validate($0) })
        coordinator.arm()

        #expect(await coordinator.handle(SideStoreCertificateFixture.callbackURL()) == .imported(teamId: SideStoreCertificateFixture.teamId))
        #expect(store.current == ImportedCertificate(p12: SideStoreCertificateFixture.p12,
                                                     password: SideStoreCertificateFixture.password))
    }

    @Test func unreadableP12IsRejectedAtOpenP12() {
        let validator = SigningCertificateValidator { _ in nil }
        let certificate = ImportedCertificate(p12: SideStoreCertificateFixture.p12, password: "wrong")
        #expect(validator.validate(certificate) == .failure(.openP12))
    }

    @Test func certificateWithoutTeamIdIsRejectedAtTeamId() {
        let validator = SigningCertificateValidator { _ in "" }
        let certificate = ImportedCertificate(p12: SideStoreCertificateFixture.p12, password: SideStoreCertificateFixture.password)
        #expect(validator.validate(certificate) == .failure(.teamId))
    }
}
