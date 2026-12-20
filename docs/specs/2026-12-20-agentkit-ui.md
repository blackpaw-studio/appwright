# AgentKitUI: the agent chat UI as a shared library

Status: draft, 2026-12-20. Decisions: Evan, Leo Chat 2026-12-20 (split the wrapper; everything portable; one change including Appwright).

## Goal

Move Appwright's agent chat UI into agentkit-swift as a second library product, `AgentKitUI`, so Appwright and Ouroboros/SelfEditing (the Demo, Clean Kitchen SE) host the same chat. Appwright's chat looks and behaves as it does today, with one intended change (the user bubble, below).

## Packaging

- `AgentKitUI` is a new target and library product in agentkit-swift, in the same repo and shipped under the same tag as `AgentKit`.
- `AgentKitUI` depends on `AgentKit`. `AgentKit` never depends on `AgentKitUI` or SwiftUI-only code.
- `AgentKitUI` compiles in Swift 6 language mode with complete strict concurrency. `AgentKit` stays in v5 mode. Any AgentKit API that AgentKitUI needs gets correct `Sendable`/`@MainActor` annotations, so a v6 consumer builds without warnings from AgentKit types.
- Platforms stay as declared (iOS 17, macOS 14). UIKit-dependent code is gated with `#if canImport(UIKit)`, and the package still builds for macOS. iOS 26-only effects keep their `#available` checks.
- No dependency on EditRunKit, LiveContainer, previews, the project browser, `SigningStore`, `DebugLaunch` or any Appwright store.

## State: AgentChatViewModel

- Appwright's `AgentChatSession` and its Attachments, Review and Steer extensions split in two:
  - **`AgentChatViewModel`** (AgentKitUI, `@MainActor @Observable`) holds the portable UI state: composer draft and attachments, needs-key and last-error state, steering, review, pending request and retry, and chat list selection. It is created from a host-owned `AgentChat`. The host keeps building `AgentChat`, with its `ToolPolicy`, `refusesUnoffered`, the build tool via `AgentBuilding`, and its project store. AgentKitUI never constructs or configures them.
  - **Appwright's remainder** stays in the app: launch status, pipeline notices, debug launch hooks, and the settings and runtime wiring.
- Host-specific data reaches the view model through one small protocol, `AgentChatHost` (exact shape in the plan). It covers:
  - the model list and current model (replaces the `AgentSettingsModel` dependency);
  - the "add an API key" action;
  - an optional launch or run result line (replaces `LaunchStatus`/`LaunchLine` coupling).

  Each member has a default, so a minimal host implements nothing.

## Views and slots

AgentKitUI ships everything portable:
- **Chat views:** the chat view (transcript, live log, turn headers, file/diff cards, build-failed rows, ask_user cards, network-approval card, reply text, follow-latest button, attachments composer/picker/chips, status accessory, review section, model badge).
- **Pickers and lists:** the model picker and the chat list.

Host slots, as `@ViewBuilder` generic parameters with `EmptyView` defaults:
- `toolbar`: extra toolbar content beside the built-in More menu (Ouroboros: Revert / History / Share).
- `status`: a status line above the composer (Ouroboros: build progress; Appwright: pipeline notices and agent-check banner).

The chat view does not present itself. The host puts it in a sheet, overlay or window. Appwright's sheet shell (close button, settings/add-key sheets) stays in Appwright.

**Navigation.** The top-level chat view owns its `NavigationStack`, so its header bar, toolbar slot and More menu work in any container, including a bare overlay `UIWindow`. Hosts must not wrap it in another `NavigationStack`. The host passes the leading close/dismiss control in through the toolbar slot.

**Feature switches.** `AgentChatFeatures` is an option set on the view; the default is all on. It hides:
- the chat list, along with New Chat and Chats in the More menu;
- the model picker; the model badge stays read-only;
- the network-approval card, which is then auto-denied as today when unapproved.

SelfEditing uses a single thread with a fixed model, so it turns off the chat list and the model picker.

Stays in Appwright: `AgentPromptSheet` (new-app prompt), `BuildContract`/`BuildSession`/`BuildStatusView`, `PipelineNoticeView`, `AgentCheckBanner`, and the sheet shell. Each plugs in through the slots or `AgentChatHost`.

## User bubble shows what the user typed

- A sent user message displays only the request's `prompt`.
- The context added by `AgentChatMessage.compose` (file list, changed-files note, attachments text, notes) is still sent to the model but never shown in the bubble.
- Sent attachments still show as chips.
- Bubbles are matched to their request exactly, by message identity, not by text or substring. After an interrupted send, two requests can share one trailing user message, and each still shows its own prompt.
- Messages that carry only context are never shown as user bubbles. This covers the answer and resume paths (`AgentChat.swift:313`, `:488`), which create a user message holding only the changed-files note or the continue note. They are hidden. If AgentKit has no request-to-message link to match on, AgentKit gains a minimal, additive one; the plan defines it.
- This applies in both apps, and it is the only intended visible change in Appwright.

## Theming

- System colors, semantic styles and the environment `.tint` only. No Appwright brand values.
- Success, warning and failure keep green, orange and red. The fixed black/white in the agent-check and question cards become semantic colors.

## Acceptance

1. Appwright, built against the AgentKitUI branch, matches today in before/after screenshots of every chat state in the existing screenshot/scenario harness. The only visual difference allowed is the user bubble change.
2. Both suites are green: Appwright's, and agentkit-swift's including the existing tool-spec golden test. sdk-e2e passes and an IPA builds.
3. A minimal host compiles in Swift 6 complete strict concurrency for iOS 26 with no AgentKitUI or AgentKit concurrency warnings. The host is a test target in agentkit-swift, so this check doesn't depend on another repo. It:
   - uses its own `AgentChat`;
   - fills both slots;
   - turns off the chat list and the model picker;
   - shows the chat without an enclosing `NavigationStack`.
   
   Moving SelfEditing onto AgentKitUI is a separate Ouroboros change after the tag.
4. Tests:
   - unit tests for the bubble text: prompt only, exact per-request matching after an interrupted send, and context-only messages hidden;
   - unit tests for `AgentChatViewModel` state transitions moved from Appwright's existing session tests;
   - a check that `AgentKit` has no dependency on `AgentKitUI`.
5. Ouroboros reviewed this spec against its requirements on 2026-12-20; its 4 additions are folded in.

## Rollout

- AgentKitUI on an agentkit-swift branch; Appwright on its own branch, depending on that branch locally.
- Then one push batch for Evan's approval: the agentkit-swift tag, and Appwright pinned to that exact tag with both Package.resolved files updated.
- No push, tag or merge to main without that approval.

## Out of scope

- Changing core AgentKit behavior, tools or prompts. The only AgentKit change allowed is the additive request-to-message link, if needed.
- macOS UI support beyond compiling.
- Localization.
- Redesigning the chat.
- Moving Appwright's launch/build UI.
