import EditRunKit
import Foundation

/// Reads a user-picked p12 for import. The size cap applies before the bytes are loaded, so a huge file can't
/// exhaust memory, and the security-scoped access ends as soon as the read does.
@MainActor
enum P12FileReader {
    static func read(_ url: URL, limit: Int = CertificateImportCoordinator.maxFileSize) throws -> Data {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CertificateImportRejection.fileTooLarge }
        return data
    }
}
