# Plan: AgentKitUI (spec `docs/specs/2026-12-20-agentkit-ui.md` @ bf31ba4)

The spec is the source of truth. Line refs are as of agentkit-swift 0.1.2 (72a010c) and Appwright bf31ba4.

## Verified facts the plan rests on
- `AgentChat`, `AgentChatMessage.compose`, `ProjectStore`, `ModelPickerModel` and `ScriptedBackend` (public fake) all live in **AgentKit**, not EditRunKit.
- **The request→message link already exists:** `firstMessageIndex` on `AgentRequestSummary`, `AgentOpenRequest`, `AgentPendingRequest`, `AgentFailedRequest` and `AgentInterruptedRequest.open`. `AgentMessage` has no id and isn't Codable; threads persist through `AgentThreadCodec`.
- **Shared-message mechanism:** `send` joins a trailing user message (`AgentChat.swift:272` → `appendingUserContent`). A failed request whose tail is a user message, followed by a new send, leaves two summaries with the same `firstMessageIndex`. `abandoning` covers the interrupted case (`AgentInterrupted.swift:44-68`).
- **Context-only user messages:**
  - continue note: `AgentChat.swift:315,317`
  - answer tool_result plus note: `:485-489`
  - undo note: `:633`
  - restore note: `:677`
- **Appwright UI:**
  - The prompt row already renders `request.prompt`, never message text (`AgentChatHistory.swift:45,140,181`).
  - Chips come from `request.attachments`.
  - `AgentChatSheet` owns the `NavigationStack` and More menu (`:69,360-378`).
- **Session tests:** none exist. Coverage is the `-…-e2e` launch-flag scenarios (`host/Sources/*E2E.swift`, `scripts/sim-*-e2e.sh`).
- **AgentKit pins:** `host/project.yml:36-38` and `host/EditRunKit/Package.swift:10`. Resolved files: `host/Package.resolved`, `host/EditRunKit/Package.resolved`, the xcworkspace `Package.resolved`, plus `project.pbxproj`.
- **Goldens and the strict-tool cap (agentkit-swift):**
  - `ToolPolicyGoldenTests.defaultPolicyReproducesGolden` against `Fixtures/tool-specs-golden.txt`
  - `AgentGoldenTests` (request and prompt goldens)
  - the 20-strict-tool cap: `AgentToolsTests.swift:12-31` (`ClaudeRequest.maxStrictTools`)
- **The `import SwiftUI` hits in `Sources/AgentKit` are inside template string literals.** The layering check must not grep for SwiftUI.

## Execution
- **Dispatches:**
  - Steps 2–8: one `implement` dispatch in agentkit-swift (effort high).
  - Steps 9–11: one `implement` dispatch in Appwright (effort high).
  - Steps 1 and 12: `implement` at medium.
  - Review gate: `review` on both diffs, with a capped timeout (see the review.security stall memory).
- **Builds:** anything that runs Xcode for more than about 2 minutes uses `heavy …` with run_in_background. `scripts/build-device-ipa.sh` queues itself; never wrap it in `heavy`.
- **Simulator:** shut down every UDID the run boots. Run `df -h /System/Volumes/Data` before the IPA and archive builds.

## Steps

**0. Branches (both repos).**
- agentkit-swift: `git switch -c feat/agentkit-ui` from main@0.1.2.
- Appwright: `git switch -c feat/agentkit-ui` from spec/agentkit-ui@bf31ba4.

**1. Appwright: "before" screenshots, captured before any code change.**
- New `scripts/sim-agentkit-ui-parity.sh <outdir>`:
  - Reuse `shoot()` from `scripts/sim-agent-review-screens.sh`.
  - Enumerate every `agent*` scene from the `UIDemo` enum (`host/Sources/UI/UIDemo.swift:32-95`), not a hand-written list.
  - Capture light, dark and AX5 for each scene.
- Build and install the Debug app: `cd host && xcodegen && heavy xcodebuild -project OnDeviceSwift.xcodeproj -scheme OnDeviceSwift -configuration Debug -destination "id=$(cat ../work/sim-udid)" -derivedDataPath ../work/build/parity build`, then `xcrun simctl install $(cat work/sim-udid) <app>`.
- Then run `scripts/sim-agentkit-ui-parity.sh work/dist/parity/before`. No TDD; it's a glue script.

**2. agentkit: package skeleton and layering check.**
- Starting test: `scripts/check-layering.sh` fails because there is no `AgentKitUI` target. The script asserts:
  - `swift package dump-package | jq` shows an `AgentKitUI` library product;
  - the `AgentKit` and `AgentActivityModel` target dependencies don't include `AgentKitUI`;
  - `! grep -rnE '^\s*import AgentKitUI' Sources/AgentKit Sources/AgentActivityModel`.
- `Package.swift` changes:
  - add target `AgentKitUI` (deps: `AgentKit`; `swiftSettings: [.swiftLanguageMode(.v6)]`) and its product;
  - add test targets `AgentKitUITests` and `AgentKitUIHostTests`, both v6;
  - keep `AgentKit` in v5.
- Add the script to CI next to `swift test`.
- Verify: `scripts/check-layering.sh && swift build`.

**3. agentkit: user turns (the bubble logic).**
- New file: `Sources/AgentKitUI/Transcript/AgentChatUserTurn.swift`.
- Starting tests (`Tests/AgentKitUITests/UserTurnTests.swift`). They drive a real `AgentChat` with `ScriptedBackend`, a temp `ProjectStore` and a re-declared `FakeBuilder`:
  - (a) **Prompt only:** a send with notes, changed files and an attachment gives `turn.prompt == typed`. The composed text never appears in any turn.
  - (b) **Exact matching:** an API failure before any reply, then a new send: two requests share `firstMessageIndex`, and each turn shows its own prompt in order. Variant: a killed open request (thread fixture with `openRequest`), then a new send, takes the `abandoning` path.
  - (c) **Context-only hidden:** continue note, answer plus changed-files note, undo, restore: no turn at those message indices.
  - (d) **Link stability:** the message at each request's `firstMessageIndex` is unchanged after a later checkpoint or finish. This guards the positional link.
- **Link decision:** turns are derived from requests, never from messages. No AgentKit change is needed.
- **Contingency, only if (d) fails:** add an optional `AgentMessage.id: UUID?` and the matching id on the request records. Additive, decoded as nil from old files.
- Verify: `swift test --filter UserTurnTests`.

**4. agentkit: concurrency annotations, driven by a compile check.**
- Starting check: a stub `Tests/AgentKitUIHostTests/HostCompileTests.swift` that builds its own `AgentChat` under v6.
- Build: `heavy xcodebuild build-for-testing -scheme agentkit-swift-Package -destination 'generic/platform=iOS Simulator' 2>&1 | tee $SCRATCH/ios.log`.
- The check is `grep -E '(Sources/AgentKit|Sources/AgentKitUI|Tests/AgentKitUI)[^:]*:[0-9]+:[0-9]+: warning:' $SCRATCH/ios.log`, which must be empty.
- Add `Sendable` / `@MainActor` / `@Sendable` only where it warns. Candidates: `ProjectStore` (its `makeUUID`/`now` closures), and `AgentChat.init`'s `clock`/`persist` closures. No behavior change.
- Verify: the grep above, plus `swift test`. Goldens and the strict cap must stay green.

**5. agentkit: `AgentChatHost`, `AgentChatFeatures`, `AgentChatViewModel`.**
- Port the portable half of `AgentChatSession` and its +Attachments/+Review/+Steer extensions (`host/Sources/Agent/`, partition in the API section). Leave out the Appwright members listed there.
- Starting tests (`Tests/AgentKitUITests/ViewModelTests.swift`), one per transition:
  - send clears the draft and attachments; a failed send restores the draft and sets `lastError`;
  - no key for the next model sets `needsKey` and calls `host.requestAPIKey`;
  - `pending` shows during a send; retry after an API failure; answer; continue interrupted; resume paused; cancel;
  - steer: enqueue, then withdraw, then delivered;
  - review: start, then result or error;
  - chats: new, reopen, rename, delete;
  - `pickModel` locks after the first request;
  - with `.networkApproval` off, a pending approval is answered as denied and no card state is exposed.
- Take expectations from the session code and the E2E scenarios: `AgentSteerE2E`, `AgentChatRetryE2E`, `AgentChatHistoryE2E`, `AgentChatReviewE2E`, `AgentChatAnswerE2E`.
- Verify: `swift test --filter ViewModelTests`, plus the step 4 grep.

**6. agentkit: move the portable views.**
- Move to `Sources/AgentKitUI/Views/`:
  - from `host/Sources/UI`: AgentChatHistory, AgentLogView, AgentFileCard, AgentSharedViews (badge and rows), AgentQuestionCards, AttachmentComposer, AttachmentPicker, AgentAttachmentRow, AgentReviewSection, ModelPickerView, AgentChatList, AgentStatusAccessory, NetworkApprovalCard, NetworkAccessSheet, AgentReplyView, AgentFeedFollowViews, CoveredTextView;
  - helpers: `IconRow` from `IconLayout.swift:30` and `AssetThumbnail` from `AssetsSheet.swift:463`. Make them public; Appwright imports them back.
- Seams:
  - `LaunchStatus`/`LaunchLine` → `host.resultLine(forRequest:)`;
  - `PipelineNoticeView.blockedText` → the status slot;
  - `SheetCloseButton` → an internal `ChatCloseButton`;
  - `AgentSettingsModel` → host model members;
  - `DebugLaunch` → `viewModel.route`;
  - `UIPasteboard`/`PhotosUI` behind `#if canImport(UIKit)`; keep `#available`.
- Theming: no brand values. `AgentQuestionCards.swift:74` `Color.white` changes per D3.
- No unit tests (UI styling exception). Verify: `swift build` on macOS, the iOS build plus the warnings grep, and `swift test`.

**7. agentkit: `AgentChatView`.**
- Owns its `NavigationStack`: title and subtitle, principal header, model picker through `navigationDestination`, More menu (Chats and New Chat only with `.chatList`; Undo Agent Changes), New Chat/Undo `confirmationDialog`, chat-list sheet.
- The toolbar slot sits beside More; the status slot sits above the composer.
- Starting test: `AgentChatChromeTests`. It checks pure VM-level gating: `moreMenuItems(features:)`, `showsModelPicker`, and the badge being read-only without `.modelPicker`.
- Verify: `swift test`, plus the iOS build plus the grep.

**8. agentkit: the minimal Swift 6 host (acceptance 3).**
- In `AgentKitUIHostTests`:
  - a `final class Host: AgentChatHost {}` with no members;
  - its own `AgentChat`;
  - `AgentChatView(model:, features: [.networkApproval]) { ToolbarItem(.cancellationAction) {…}; ToolbarItem(.primaryAction) {…} } status: { Text("Building…") }`;
  - no enclosing `NavigationStack`, hosted in a `UIHostingController` under `#if canImport(UIKit)`.
- Verify: the step 4 iOS 26 build-for-testing grep is empty, and `heavy xcodebuild test -scheme agentkit-swift-Package -destination 'platform=iOS Simulator,name=<iOS 26 device>' -only-testing AgentKitUIHostTests` passes. Commit.

**9. Appwright: local dependency (config, no TDD).**
- `host/project.yml`: `packages.AgentKit: { path: /Users/evan/.leo/agents/agentkit-swift }`, and add the `AgentKitUI` product to `OnDeviceSwift`.
- `host/EditRunKit/Package.swift`: `.package(path: "/Users/evan/.leo/agents/agentkit-swift")`.
- The paths are absolute so Leo worktrees resolve. Both places switch together, or SwiftPM reports a package identity conflict.
- Commit as `chore: DEV ONLY local agentkit path`.
- Verify: `cd host && xcodegen`, `cd EditRunKit && swift test`, then the step 1 Debug build.

**10. Appwright: rewire.**
- `AgentChatSession` shrinks to the Appwright remainder: it owns `AgentChatViewModel`, builds `AgentChat` exactly as today (`AgentChatSession.swift:241-260`), and conforms to `AgentChatHost`.
- `AgentChatSheet` becomes the shell:
  - `AgentChatView(model:, features: .all)`, with `SheetCloseButton` passed in the toolbar slot;
  - `PipelineNoticeView` and the agent-check notice passed in the status slot;
  - Settings and Add-key sheets attached outside the view;
  - `DebugLaunch` sets `viewModel.route`.
- Delete the moved files, and update `AgentChatDemo*`, `UIDemo*`, `ProjectView.swift:219`, the accessory call sites and the `*E2E.swift` harness.
- Starting tests (the regression net):
  - `cd host/EditRunKit && swift test` (including `ToolPolicyCheckTests`);
  - `scripts/sim-agent-chat-e2e.sh`, `sim-agent-steer-e2e.sh`, `sim-agent-steps-e2e.sh`, `sim-agent-e2e.sh`, all green before and after.

**11. Appwright: parity.**
- Rebuild, then run `scripts/sim-agentkit-ui-parity.sh work/dist/parity/after`.
- Pixel-diff against `before` (ImageMagick `compare -metric AE`, or a PIL script if `compare` is missing).
- Expected result: zero diffs, because Appwright already shows the prompt. Every non-zero diff is a defect unless it is the bubble.
- Inspect at native pixels. Return a contact sheet path to the orchestrator to post.

**12. Integration gate.**
- agentkit: `swift test`, `scripts/check-layering.sh`, iOS build plus the grep.
- Appwright:
  - EditRunKit `swift test`;
  - the step 10 E2E scripts;
  - `heavy scripts/sdk-e2e.sh` (background);
  - `scripts/build-device-ipa.sh <tag>` (background). First confirm the script doesn't create or push git tags.
- Then the review gate, at bar P0/P1 plus anything a real user can hit.

**13. Pin (orchestrator only, after Evan approves the push batch).**
- agentkit-swift: merge `feat/agentkit-ui` into main, tag `0.2.0` (D4), push.
- Appwright:
  - `project.yml`: back to `url` + `exactVersion: 0.2.0`;
  - `EditRunKit/Package.swift`: `exact: "0.2.0"`;
  - `xcodegen`, `cd host/EditRunKit && swift package resolve`, `xcodebuild -resolvePackageDependencies`;
  - commit the 3 `Package.resolved` files and the pbxproj, rebuild, rerun step 12 smoke checks.

## Public API sketch (AgentKitUI)
```swift
public struct AgentChatFeatures: OptionSet, Sendable {
  public let rawValue: Int
  public static let chatList = Self(rawValue: 1), modelPicker = Self(rawValue: 2), networkApproval = Self(rawValue: 4)
  public static let all: Self = [.chatList, .modelPicker, .networkApproval]
}
public struct AgentChatResultLine: Equatable, Sendable {      // replaces LaunchStatus/LaunchLine
  public enum Tone: Sendable { case neutral, success, warning, failure }   // green/orange/red
  public var systemImage: String, text: String, tone: Tone, isInProgress: Bool
}
@MainActor public protocol AgentChatHost: AnyObject {          // every member defaulted in an extension
  var defaultModel: AgentModel? { get }                         // nil → the thread's model
  func resolveModel(_ ref: ModelRef) -> AgentModel              // default ModelMetadataTable.resolve
  func makeModelPicker(_ mode: ModelPickerMode, current: ModelRef?) -> ModelPickerModel?  // nil → picker hidden
  func hasKey(for ref: ModelRef) -> Bool                        // default true
  func requestAPIKey(for provider: ModelProvider)               // default no-op
  func resultLine(forRequest index: Int) -> AgentChatResultLine?   // default nil
  // D1, not in the spec's list:
  func requestWillStart(); func requestDidFinish(_ s: AgentRequestSummary?); func projectFilesChanged()
}
public struct AgentChatUserTurn: Identifiable, Equatable, Sendable {   // the request→bubble link
  public enum ID: Hashable, Sendable { case request(position: Int), active, interrupted }
  public let id: ID, prompt: String, attachments: [AttachmentRef], messageIndex: Int  // = firstMessageIndex
  public static func turns(in thread: AgentThread?, active: AgentChatViewModel.PendingRequest?,
                           interrupted: AgentInterruptedRequest?) -> [Self]          // derived from requests only
}
@MainActor @Observable public final class AgentChatViewModel {
  public init(chat: AgentChat, host: any AgentChatHost, attachmentStore: /* ProjectStore.attachmentStore(for:) type */,
              screenshotStore: (any ScreenshotStore)? = nil)
  public let chat: AgentChat
  public var draftText: String; public var attachments: [ComposerAttachment]; public var returnedDraft: String?
  public var needsKey: Bool; public var lastError: String?; public var pending: PendingRequest?
  public var reviewingIndex: Int?; public var reviewErrors: [Int: String]; public var route: AgentChatRoute
  public var userTurns: [AgentChatUserTurn] { get }; public var chats: [ChatEntry] { get }
  public func send() async; func retry() async; func answer(_: [AgentAnswer]) async; func continueInterrupted() async
  public func resumePaused() async; func cancel(); func steer(_: String); func withdrawSteer(_: UUID)
  public func review(requestIndex: Int) async; func newChat(); func reopen(_: UUID); func rename(_: UUID, _: String)
  public func deleteChat(_: UUID); func pickModel(_: ModelRef); func undo()
}
public enum AgentChatRoute: Hashable, Sendable { case transcript, chats, modelPicker, confirmNewChat, confirmUndo }
public struct AgentChatView<Toolbar: ToolbarContent, Status: View>: View {
  public init(model: AgentChatViewModel, features: AgentChatFeatures = .all,
              @ToolbarContentBuilder toolbar: () -> Toolbar, @ViewBuilder status: () -> Status)
}  // + constrained inits defaulting Toolbar == AgentChatNoToolbar and/or Status == EmptyView (D2)
```
- **Portable members:** composer, drafts, `needsKey`, `lastError`, `unusableReason`, `pending`, `returnedDraft`, `answerDraft`, `stream`, review, steer, chats, model pick, and the request actions.
- **Stays in Appwright:**
  - editor hooks and the editor itself;
  - `ProjectStore` / `Project` wiring, builder / launch build, `isPreviewOpen`;
  - background services and coordinator, idle timer;
  - run recorder, screenshots root, checkpoints UI;
  - `AgentSettingsModel` and `DebugLaunch`.

## Parity checklist (light, dark, AX5 each; the script enumerates these from `UIDemo`)
- **Chat:** `agent-chat-` + empty, model-picker, model-picked, running, background-off, streaming, steer-queued, steer-delivered, history, banner, failed, context-full, unusable, interrupted, retry, answer, built-reply, review-findings, review-clean, cost-partial, cost-tiny, assets, screenshot, steps, steps-failed, run-hang, tests, attachments, attachments-seen, attachments-pasted, web, shot-draft.
- **Chat list:** agent-chats, agent-chats-rename, agent-chats-delete, agent-newchat-confirm.
- **Questions, approval, accessory and other:** agent-ask, agent-ask-arrives, agent-network-ask, agent-accessory, agent-accessory-ask, agent-prompt, agent-running, agent-success, agent-failed, agent-needskey, agent-check*, agent-live-*, agent-activity*.
- **Smoke only (stays in Appwright):** agent-eval*.

## Decisions the spec didn't settle (recommendation first)
- **D1. Lifecycle hooks on `AgentChatHost`.** Appwright needs post-request launch builds, editor reload after undo or restore, the background coordinator, the idle timer and the run recorder. Today the session does these around each action, and the library's view now calls the view model directly.
  - Recommend: the 3 defaulted hooks shown in the sketch.
  - Alternative: Appwright observes `chat.thread` itself, which is fragile.
- **D2. Toolbar slot type.** The slot must place a leading close control and trailing items, so it has to be `ToolbarContent`, not a `@ViewBuilder` `View`.
  - Recommend: `@ToolbarContentBuilder`, with a library `AgentChatNoToolbar` default instead of `EmptyView`. Check in a screenshot that the empty default adds no blank item.
- **D3. White on accent in the question cards (`AgentQuestionCards.swift:74`).** Any adaptive semantic color changes dark mode, which breaks parity.
  - Recommend: an AgentKitUI token `onAccent` that resolves to white in both modes.
  - Alternative: accept the dark-mode diff.
  - The agent-check card's fixed black (`AgentCheckBanner.swift:162,197`) stays in Appwright with that file. Recommend leaving it alone.
- **D4. Tag.** Recommend `0.2.0`: a new product plus annotation changes. The alternative is 0.1.3.
- **D5. Settings sheet entry.** If Settings opens from inside the chat (not only the add-key flow), the host needs `openSettings()`. The implementer confirms in `AgentChatSheet.swift:87-110` and adds a defaulted member only if it's needed.

## Risks and open questions
- **Spec premises:**
  - Appwright already shows only `request.prompt`, so the "bubble change" is invisible there. The library guarantees it for Ouroboros.
  - There are no session unit tests to move, so step 5 writes new ones from the E2E expectations.
- **Chips on a shared message:** `summary.attachments` collects every attachment in the message at `firstMessageIndex` (`AgentChat.swift:596`). After a failed send plus a new send, the later request also shows the earlier chips. The spec requires exact matching only for the prompt. Making chips exact needs an additive AgentKit field on the request records; recommend accepting this as a known edge.
- **Positional link:** if context trimming ever rewrites stored messages, the indices shift. Step 3(d) guards this, and the contingency id is ready.
- **Resolved files:** the spec says "both Package.resolved files", but there are 3 tracked ones plus the pbxproj. Update all of them.
- **Annotations on AgentKit public closures (`@Sendable`)** can raise new warnings in EditRunKit's v5 consumers (warnings, not errors). Rerun EditRunKit `swift test` after step 4.
- **Screenshot timing:** the 6-second settle in the capture scripts can flake on a loaded host. Rerun any diffing scene once before treating the diff as a defect.
- **IPA build:** `build-device-ipa.sh` needs a tag argument. Confirm it doesn't tag or publish before the gate run.
- **Review size:** the diff is large (about 3.5k lines moved). Review it as a move: diff the moved files with `git diff -M`, and focus on the seams.

## Orchestrator resolutions (2026-12-20)
- **D1:** add the 3 lifecycle hooks to `AgentChatHost`, each with a default.
- **D2:** the toolbar slot is a `@ToolbarContentBuilder`, defaulting to `AgentChatNoToolbar`. A screenshot confirms no blank toolbar item appears.
- **D3:** add an `onAccent` token that is white in both modes, so dark mode stays at parity. Leave the agent-check banner's black alone (it stays in Appwright).
- **D4:** tag `0.2.0`. Evan confirms it at the push-batch approval.
- **D5:** the implementer checks; add a defaulted `openSettings()` only if Settings opens from inside the chat.
- **Chips on a shared message:** accepted as a known edge, recorded in the PR notes. The spec requires exact matching only for the prompt.
- **Spec notes:** Appwright already shows only `request.prompt`, so the bubble rule is a library guarantee and makes no visible change in Appwright. There are no session unit tests to move, so step 5 writes new ones from the E2E expectations. That satisfies spec acceptance 4.
