import AgentKit
import AgentKitUI
import EditRunKit
import SwiftUI

/// The project's agent chat in a sheet: `AgentChatView` from AgentKitUI with Appwright's close button, the check toast,
/// and the Settings and Add-key sheets it raises. Presented from the project screen with medium and large detents;
/// the editor stays visible behind it.
struct AgentChatSheet: View {
    @Bindable var session: AgentChatSession
    let env: EditorEnvironment

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(RuntimeServices.self) private var runtime
    init(session: AgentChatSession, env: EditorEnvironment) {
        self.session = session
        self.env = env
        session.launchStatus = { env.builder.launchStatus }
        session.onComposerChange = { env.scenario?.composerChanged($0) }
    }

    var body: some View {
        AgentChatView(model: session.model, features: .all) {
            ToolbarItem(placement: .cancellationAction) { SheetCloseButton() }
        }
        .agentChatTopOverlay { checkToast }
        .environment(\.attachmentFileImporter, .copying)
        .sheet(isPresented: $session.isSettingsRequested) {
            SettingsStack(settings: env.agentSettings)
        }
        // No key for the next request: the "Add an API key" sheet, not Settings. The session clears its flag, and the
        // model's `needsKey`, however the sheet closes.
        .sheet(isPresented: $session.isAddKeyRequested) {
            // The chat's own model (its thread's, or a held pick) needs its own provider's key.
            AddAPIKeySheet(settings: env.agentSettings, chatProvider: session.chat.nextRequestModel(selected: nil)?.provider)
        }
        .onAppear {
            if DebugLaunch.contains("agent-chat-model-picked") {  // the screenshot scene
                session.model.pickModel(ModelRef(provider: .anthropic, id: DemoModelID.haiku))
            }
        }
    }

    /// "Check finished" / "Check found a problem" after an agent check that closed the app; it goes by itself.
    private var checkToast: some View {
        let checks = runtime.launcher.agentChecks
        return ZStack {
            if let toast = checks.toast {
                AgentCheckToastView(toast: toast) { checks.dismissToast(toast.id) }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.35), value: checks.toast)
    }
}
