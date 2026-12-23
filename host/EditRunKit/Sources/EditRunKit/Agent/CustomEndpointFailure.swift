import AgentKit
import Foundation

/// Why a custom model has no backend. Its own type, not an `AgentError` with a ready-made string, so the screen and the
/// run's record each word it for their reader; the sentence reads like any other invalid response.
public enum CustomEndpointFailure: AudienceDescribing {
    case notSetUp
    case notAllowed

    public func description(for audience: TextAudience) -> String {
        let reason: LocalizedStringResource = switch self {
        case .notSetUp: LocalizedStringResource("No custom endpoint is set up. Add one in Settings → Providers.", bundle: .module)
        case .notAllowed: LocalizedStringResource("The custom endpoint's URL isn't allowed. Fix it in Settings → Providers.", bundle: .module)
        }
        return AgentError.invalidResponse(reason.string(for: audience)).description(for: audience)
    }
}
