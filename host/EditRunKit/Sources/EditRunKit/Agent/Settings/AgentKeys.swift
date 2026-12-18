import Foundation

/// Where the API key lives. The host backs this with the Keychain; nothing else may persist the key.
public protocol AgentKeyStoring {
    func readKey() throws -> String?
    func saveKey(_ key: String) throws
    func deleteKey() throws
}

public enum KeyCheck: Equatable, Sendable {
    case valid
    case invalid
    case error(String)
}

/// Checks a key against the API. `StoreKeyChecker` is the real one: the key check is the model-list fetch, cached.
public protocol KeyChecking: Sendable {
    func checkKey() async -> KeyCheck
}

/// Where a key's check stands, as the Settings screen shows it.
public enum KeyTestState: Equatable, Sendable {
    case idle
    case testing
    case valid
    case invalid
    case failed(String)
}

public enum AgentKeys {
    /// Shown when a pasted key has spaces, line breaks or other characters no API key has.
    public static let malformedKeyMessage = "That doesn't look like an API key. Paste it without spaces or line breaks."
}
