import AgentKit
import Foundation

/// The wording, apart from the compiler: `scripts/check-xcstrings-oracle.sh` builds that file alone, without the
/// package's resource bundle. `reason` is compiler output and stays English.
extension CatalogError: AudienceDescribing {
    public func description(for audience: TextAudience) -> String {
        switch self {
        case .malformed(let file, let reason):
            LocalizedStringResource("\(file) isn't a valid string catalog: \(reason)", bundle: .module).string(for: audience)
        case .unsupported(let key, let file):
            LocalizedStringResource("\(file): \"\(key)\" uses a device variation, which isn't supported. Use a plain string or a plural variation instead.",
                                    bundle: .module).string(for: audience)
        case .overBudget(let file, let reason): "\(file) \(reason)"
        }
    }
}
