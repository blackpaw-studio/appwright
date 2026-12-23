@testable import AgentKit
import Foundation
import Testing
@testable import EditRunKit

/// A custom model with no usable endpoint fails the run: the person reads why, the run's record keeps English.
@Suite struct EndpointFailureTests {
    @Test(arguments: [(CustomEndpointFailure.notSetUp, "Invalid response: No custom endpoint is set up. Add one in Settings → Providers."),
                      (.notAllowed, "Invalid response: The custom endpoint's URL isn't allowed. Fix it in Settings → Providers.")])
    func readsAsBeforeInEnglishAndStaysEnglishForTheRecord(failure: CustomEndpointFailure, english: String) {
        #expect(failure.localizedDescription == english)
        TextAudience.$userTransform.withValue({ "⟦\($0)⟧" }) {
            #expect(failure.localizedDescription.hasPrefix("⟦"))
            #expect(failure.message(for: .model) == english)
        }
    }
}
