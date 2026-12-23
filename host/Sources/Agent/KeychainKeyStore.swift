import AgentKit
import EditRunKit
import Foundation
import Security

/// One API key (Anthropic's, or the optional Brave Search key) as a generic-password Keychain item readable only
/// while the device is unlocked and never migrated off it. This is the only place the app persists a key. It never
/// logs or prints one.
struct KeychainKeyStore: AgentKeyStoring {
    /// Appwright's identity names every service; the strings match what earlier builds saved under.
    private static let identity = AgentIdentity()
    /// The Anthropic key. Its identity predates the Brave key, so keys saved by earlier builds keep working.
    static let anthropic = KeychainKeyStore(service: identity.keychainService("anthropic"), account: "api-key")
    /// The user's own Brave Search key, behind `web_search`.
    static let braveSearch = KeychainKeyStore(service: identity.keychainService("brave-search"), account: "api-key")
    static let openAI = KeychainKeyStore(service: identity.keychainService("openai"), account: "api-key")
    static let deepSeek = KeychainKeyStore(service: identity.keychainService("deepseek"), account: "api-key")
    static let openRouter = KeychainKeyStore(service: identity.keychainService("openrouter"), account: "api-key")
    /// The optional GitHub personal access token, used only to import private repos.
    static let gitHub = KeychainKeyStore(service: identity.keychainService("github"), account: "token")
    /// The custom endpoint's key, when its server needs one.
    static let custom = KeychainKeyStore(service: identity.keychainService("custom"), account: "api-key")

    /// Each model provider's key.
    static func provider(_ provider: ModelProvider) -> KeychainKeyStore {
        switch provider {
        case .anthropic: .anthropic
        case .openai: .openAI
        case .deepseek: .deepSeek
        case .openrouter: .openRouter
        case .custom: .custom
        }
    }

    let service: String
    let account: String

    init(service: String, account: String) { self.service = service; self.account = account }

    /// Audience-aware: a tool that reads the GitHub token can hand this to the model.
    struct KeychainError: AudienceDescribing {
        let status: OSStatus
        func description(for audience: TextAudience) -> String {
            let text = SecCopyErrorMessageString(status, nil) as String? ?? "status \(status)"
            return LocalizedStringResource("Keychain error: \(text)").string(for: audience)
        }
    }

    private var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func readKey() throws -> String? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &item) {
        case errSecSuccess: return (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
        case errSecItemNotFound: return nil
        case let status: throw KeychainError(status: status)
        }
    }

    /// Updates in place when the item exists, so a failure never loses the previous key.
    func saveKey(_ key: String) throws {
        let data = Data(key.utf8)
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(identity as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(identity.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func deleteKey() throws {
        let status = SecItemDelete(identity as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
