import Foundation

/// Decides whether an imported certificate can sign, using only the reader the runtime later signs with.
///
/// No SecPKCS12Import pre-check: SideStore exports a p12 with no MAC and no encryption (CodeSignKit
/// `PKCS12Builder`), which Security rejects with errSecDecode while LiveContainer's ZSign/OpenSSL reader opens it.
public struct SigningCertificateValidator: Sendable {
    /// LiveContainer's `getCertTeamIdWithKeyData` (ZSign/OpenSSL): nil if the p12 can't be opened with the
    /// password, "" if it opens but has no team ID (certificate OU).
    private let readTeamId: @Sendable (ImportedCertificate) -> String?

    public init(readTeamId: @escaping @Sendable (ImportedCertificate) -> String?) {
        self.readTeamId = readTeamId
    }

    public func validate(_ certificate: ImportedCertificate) -> Result<String, CertificateImportRejection> {
        guard let teamId = readTeamId(certificate) else { return .failure(.openP12) }
        guard !teamId.isEmpty else { return .failure(.teamId) }
        return .success(teamId)
    }
}
