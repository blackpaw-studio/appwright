# Live previews: Phase 0 spike plan, Phase 1 outline

Spec: `docs/specs/2026-12-15-live-previews.md` (it wins any conflict). Branch: `spike/live-previews`.
Report: `docs/history/SPIKE-live-previews.md`. Answer in order and stop at the first hard NO.

## Orchestrator decisions (2026-12-15)

These settle the plan's open questions that don't need Evan.
- **5b probe:** run it, capped at 3 fix attempts. If it fails, Q2 goes to the device.
- **Provisional GO:** allowed, following the guest-tests precedent and batch device testing. Phase 1 step 1 is the device gate.
- **Latency:** measure from build start, and report from last keystroke too (adds the 1.5 s debounce).
- **Superseded builds:** let the in-flight compile finish, then discard it unlaunched (spec updated).
- **UIKit previews:** in scope. The rewrite supports UIView and UIViewController closures.
- **Deferred to Evan at GO:** whether preview builds define `DEBUG`, and what the preview does while the agent edits files. Neither blocks the spike.

## Facts (checked 2026-12-15)
- **Candidate (b) is out.** `DeveloperToolsSupport.Preview` has no public members, and the registry type has a mangled name. Unwrapping it needs private API or reflection.
- **Candidate (a) compiles** in Swift 6 mode with Apple's compiler. `-entry-point-function-name` gives a global `_main` plus `__appwright_app_main`.
  - Rewriting in the same file keeps `private` views reachable.
  - View, UIView and UIViewController closures resolve if the two UIKit overloads are `@_disfavoredOverload`. Without it, multi-statement closures are ambiguous.
- **`@Previewable` trap.** `@Previewable @State` in a plain closure compiles, but it isn't a property of any installed View, so its state shouldn't update. Moved into a file-scope `View` struct, it typechecks. A local struct inside the builder closure crashed the compiler (signal 4).
- **Simulator.** `GuestRuntimeFactory` returns `StubGuestRuntime` there, but `project.yml` has no platform filter on LiveProcess, so a real-runtime probe is cheap to try.
- **Resize.** `AppSceneViewController.viewWillLayoutSubviews` already pushes new frames (50 ms debounce). `ODSGuestHostViewController.applySettingsFrom:` runs only on activation and host scene changes.
- **Full-screen cover.** `GuestCoverPresenter` presents whenever `launcher.isShowingGuest` is true, so inline hosting needs a presentation target.
- **No build cancellation.** The compiler runs in-process, and a second build returns `.busy`.
- **Device baseline.** Warm edit→run was 3.2 s and 4.8 s, including 2.7–4.2 s outside the recorded phases, never explained (`RESULTS.md`, Stage 6).
- **`-build-smoke` doesn't exist.** The patterns to copy are `TestsE2E.swift` + `sim-tests-e2e.sh` and `E2E.swift` + `sim-e2e.sh`.

## Phase 0

**0. Setup.** Create the branch. Check `df -h /System/Volumes/Data` (50 GB must stay free) and the load average. Use `work/sim-udid`, and note whether you booted it.

**1. Source scan (Q1).**
- Files: new `EditRunKit/Preview/PreviewScanner.swift`. `scan(_ source: String) -> [PreviewBlock]`, where a block has `index`, `name?`, `line`, the macro range and the body range.
- Failing tests first, `PreviewScannerTests`:
  - named, unnamed and several per file; traits ignored; `#Preview` in comments and strings ignored;
  - braces inside strings, interpolations and comments don't end a body; `#Previewable` and `#PreviewFoo` don't match;
  - an unterminated body yields no block and no crash.
- Verify: `cd host/EditRunKit && swift test --filter PreviewScanner`

**2. Source rewrite (Q1).**
- Files: new `EditRunKit/Preview/PreviewRewriter.swift`. `rewrite(_ source:, blocks:) -> String`.
  - Plain body: `@MainActor func __appwright_preview_<n>() -> __AppwrightPreviewRoot { __appwrightPreview { … } }`
  - Body with `@Previewable`: a `fileprivate` View struct at file scope. The declarations become members and the rest becomes `body`.
- Failing tests first, `PreviewRewriterTests`:
  - every original line keeps its line number, so diagnostics still map;
  - bodies are unchanged apart from the `@Previewable` hoist, including multi-line initializers;
  - a file without previews is returned byte-identical; leading `@available` stays attached.
- Verify: `swift test --filter PreviewRewriter`

**3. Build mode prototype (Q1).**
- Files: `BuildMode.swift` (`.preview(file:index:)`, `GuestPreviewMain.source(index:)`, `previewBundleID`), `BuildArgs.swift`, `ProjectStore.snapshotSources`, `BuildService.swift`.
  - Rewrite only the snapshot copy, never the user's file.
  - Replace the pipeline's `isTests` checks with properties that say what they mean: renames the entry, records LastBuild, may reuse, bundle suffix. Preview gets the rename and its own slot, but no Testing flags.
  - The generated main calls `UIApplicationMain` with a scene delegate whose root is the preview's hosting controller. The guest Info.plist has no scene manifest. If the scene doesn't connect, fall back to a generated SwiftUI `App` and record it.
- Failing tests first, `BuildModeTests`: preview renames the entry and excludes Testing and `Tests/`; app, tests and preview have different cache keys; the preview slot differs from the app and tests slots.
- Verify: `swift test --filter 'BuildMode|BuildArgs'`

**4. Simulator e2e of the preview guest (Q1 verdict).**
- Files: new `samples/previews/`, `host/Sources/PreviewE2E.swift` (`-preview-e2e`, DEBUG), `scripts/sim-preview-e2e.sh`; wire it in `App.swift` beside `TestsE2E`.
- The sample has a named preview of a `private` view, an unnamed one, a `@Previewable @State` one that changes its state in `.task` and prints the new value, a UIKit one, and a `TextField`.
- Start from the script failing because the mode isn't wired. It then builds each index, installs with `simctl`, checks the printed marker and takes a screenshot. It also checks that LastBuild is unchanged.
- Verify: `xcodegen generate`, then `heavy xcodebuild …` (`docs/building.md` §7b, as a background command), then `scripts/sim-preview-e2e.sh`
- **Hard NO:** the in-app compiler rejects the rewrite or the view doesn't render, with no fix short of private API. A `@Previewable`-only failure is a note.

**5. Inline hosting (Q2).**
- Files: `GuestLauncher` (`presentation: .cover | .inline`, set per launch), `GuestCoverPresenter.sync` (acts only on `.cover`), a DEBUG-only harness view in `PreviewE2E.swift` that reuses `GuestContainer` in a pane and in a detented sheet.
- 5a, stub: start from a failing scenario that launches inline. Assert that no cover appears, the guest's bounds equal the container's before and after a resize, and a normal Run still gets the cover.
- 5b, real-runtime probe: `-embedded-runtime` (DEBUG) selects `LCRuntimeBridge` on the simulator, with signing bypassed there only. Allow three fix attempts, then stop.
  - If it hosts, check size, resize, safe area, touch and `TextField` typing.
  - If it doesn't, record why and mark Q2 "device pending".
- Verify: `scripts/sim-preview-e2e.sh --inline`
- **Hard NO:** real hosting works but can't be laid out, touched or typed into inside a pane. A failed 5b is not a NO.

**6. Relaunch loop and compiler robustness (Q3).**
- 6a: 20 edit→build→relaunch cycles inline. Assert at most one live guest, old controllers released, the preview on screen matches the last edit, and the old preview stays up until the new build succeeds. Record the blank gap between the two.
- 6b: 100 builds in one process of sources cut off mid-edit (inside strings, braces, `@Previewable` lines, half-typed names). Assert the host survives, `otc_link_can_run_again()` stays true, and a good build still works. Record footprint every 10 builds.
- Start from the scenario failing on a missing `DONE` file, which is also how a host crash shows up.
- Verify: `scripts/sim-preview-e2e.sh --relaunch` and `--stress`
- **Hard NO:** a leak or stale scene that can't be fixed, or repeatable host crashes on ordinary half-typed code.

**7. Latency (Q4).**
- In one process: one warm-up, then 5 edits. Report the median per phase, plus time outside the phases. Bar: ≤ 3 s on the simulator.
- The stub has no signing or process launch, so label the number "without launch" unless 5b worked.
- Verify: `scripts/sim-preview-e2e.sh --timing`

**8. Report and cleanup.**
- Write the report in the `SPIKE-guest-tests.md` shape.
- Add a `work/dist/s15-retest.md` entry for Phase 1's first IPA: pane and sheet hosting, touch, resize, rotation, safe area, keyboard in a `TextField`, 10 relaunches, and edit→preview time (≤ 6 s).
- Shut down the simulator if you booted it, uninstall the guests, delete scratch output. Commit after every step.

### Running it, and the checkpoint
- The implementer runs steps 0–8 without stopping, except at a hard NO.
- **▶ GO/NO-GO, after step 8 and a fresh-context review:**
  - **GO:** needs the device numbers, so the spike alone can't reach it unless a device run happens.
  - **Provisional GO:** everything provable on the simulator passes and the device checks are open. Guest tests went ahead this way.
  - **NO-GO:** the written report. If Q2 is the only NO, Evan decides on the static snapshot.

## Phase 1 (outline, re-planned after GO)
1. **Device path first.** Harden the build mode and slot: uninstall, orphan sweep, `GuestInstaller+Ownership`, `SignPolicy`, no `onLaunched` stamp. Add a minimal pane and cut the IPA for the device checks. Tests: `GuestInstallerTests`, `OrphanSweepTests`, `SignPolicyTests`.
2. **Refresh logic** as a pure reducer with an injected clock: 1.5 s debounce, newest edit wins, pause and "out of date", resume, explicit picks while paused, file switch, close. Tests: `PreviewSessionTests`, one per rule in the spec.
3. **Build arbitration.** A superseded build stops before link and is never launched. Run closes the preview and waits for the compiler. Tests: fake builder.
4. **UI.** iPad pane, iPhone sheet, header, the five states, Issues link, crash summary with Retry. Screenshots checked against the HIG.
5. **Integration gate.** Full `swift test`, all preview scenarios, `sim-tests-e2e.sh` and `sim-e2e.sh` for regressions, IPA, retest list. Reviews: `review.concurrency` for 2–3, `review` for the rest.

## Risks
- **Compiler crash kills the app.** Auto-refresh compiles broken code far more often than Run does. Step 6b measures it.
- **In-app compiler differs from Apple's** on nested `@State` (`RESULTS.md`, Spike 2a). The file-scope struct should avoid it; step 4 proves it.
- **Re-parenting a live guest** (pane to sheet on an iPad size change) drops the scene's settings observer, so rotation and dark mode may stop updating.
- **Separate data.** The preview slot has its own container, so it won't see the app's saved data. The app's `init` doesn't run either.
- **Previews inside `#if DEBUG`.** Guest builds don't define `DEBUG` by default, so the scan finds these but the build can't.

## Phase 1 (detailed)

Branch `feat/live-previews`, cut from main after `fix/run-macro-traps` merges (both touch `BuildService` and the snapshot path); otherwise rebase before step 3. Commit per step.
Paths: `ERK` = `host/EditRunKit/Sources/EditRunKit`, tests in `host/EditRunKit/Tests/EditRunKitTests`, `App` = `host/Sources`.

### Facts this plan rests on (read 2026-12-15, not run)
- **The host can't read guest pixels** (`GuestShot.h`: composited out of process). The snapshot must come from the guest, through `OnDemandShot`.
- **"First scene" comes about 1.6 s before anything is drawn.** The snapshot needs a separate "drawn" signal.
- **A preview launch looks like the app.** It sets `runningProjectID`, `lastReport`, `lastCrash` and last-launched, and serves notifications. Run would become Stop, and the Apps tile would say running.
- **`BuildService` never queues.** Run or an agent build during a preview build gets `.busy`.
- **The agent launches the app after `isRunning` goes false** (`AgentChatSession.complete`: `finish()`, then `launchBuild()`, then `apply(steer)`).
- **The editor has about 14 separate `.sheet`s and no router.** SwiftUI shows one at a time.
- **Run folders:** no pruning of `Documents/runs` was found. Every refresh would leave an object file, an executable and an app there.
- **Autosave is 600 ms**, so a crash can lose up to that much typing unless the build flushes first.

### Order and parallel dispatches
| Wave | Steps | Parallel? |
|---|---|---|
| 1 | 1a, 1b, 2a, 3a | Yes, one worktree each; `swift test` only |
| 2 | 1c → 1d → 1e | In order. 2b can run alongside |
| 3 | 3b, 4 | Yes; simulator runs take turns (one `work/sim-udid`) |
| 4 | 5 → 6 | In order |
| 5 | 7 | Alone |

### Step 1: device path and first IPA
**1a. Slot rules.** `implement`; review: `review.security` (cap its timeout; fall back to an Opus `review`)
- Files: `ERK/Build/BuildMode.swift` (`isDerivedSlot(_:)`, `ownerBundleID(of:)`), `ERK/Runtime/GuestInstaller+Ownership.swift` (its 3 tests-slot checks), `OrphanSweep.swift`.
- `SignPolicy` keeps the app rule for previews: force-sign on first launch only. They embed no frameworks, and Run re-signs a relinked app the same way.
- Failing tests first:
  - `GuestInstallerTests`: a preview slot ignores a planted `LCDataUUID`, never gets the app's container, and reserves nothing from its own plist.
  - `OrphanSweepTests`: the preview slot goes with its project and stays while the project lives.
  - `SignPolicyTests`: pins the preview rule.
- Verify: `cd host/EditRunKit && swift test --filter 'GuestInstaller|OrphanSweep|SignPolicy|BuildMode'`

**1b. Build output rules.** `implement`; review: `review`
- `ERK/BuildArgs.swift`: preview adds `-D DEBUG` once, even if the project already sets it. App and tests args don't change.
- `ERK/Preview/PreviewRewrite.swift`: "failed to produce diagnostic for expression" inside a preview's range becomes `notAViewMessage`. Elsewhere it stays as is.
- New `ERK/Preview/PreviewRunFolders.swift`: names preview run folders `…-preview-b<N>` and picks which to delete (keep 3, never the live one). `BuildService` applies it.
- Failing tests first: `BuildArgsTests`, `PreviewDiagnosticsTests` (`{ 1 }`, `{ return }`, and the same text outside a preview), `PreviewRunFoldersTests`.
- Verify: `swift test --filter 'BuildArgs|PreviewDiagnostics|PreviewRunFolders'`

**1c. A preview isn't the app.** `implement`; review: `review.concurrency`
- New `ERK/Runtime/GuestLaunchKind.swift`: `.app | .tests | .preview`, with `stampsLastLaunch`, `countsAsRunningApp`, `servesNotifications`, `reportsToEditor`.
- `App/Runtime/GuestLauncher.swift`:
  - `launchPreview(guest:projectID:runDirectory:onLaunchID:)`.
  - Preview state lives in its own `previewProjectID` and `previewExit`. `runningProjectID`, `lastReport` and `lastCrash` stay the app's.
  - `removeInstalled` also removes the preview slot.
- Previews use their own build counter, so "Built #N" doesn't jump.
- Failing first: `GuestLaunchKindTests`; scenario `--inline` gains "no last-launch stamp, the project isn't running, deleting the project removes the slot".
- Verify: `swift test --filter GuestLaunchKind`, then `scripts/sim-preview-e2e.sh --inline --embedded`

**1d. Minimal pane.** `implement`; review: `review`
- New `App/Preview/PreviewPane.swift`, plus a toolbar toggle in `ProjectView`. Not `#if DEBUG`: the IPA is a Release build.
- Use SwiftUI `.inspector` (iOS 17, our minimum): a trailing column at regular width, a sheet at compact, with `.medium/.large` detents and background interaction. If it can't host the guest, use an `HStack` pane plus `.sheet` and record why.
- It has a preview menu and a temporary Refresh button. Step 5 replaces the button.
- Fix `GuestContainerController.show(nil)`: detach only if the guest is still its child. Otherwise the old container can strip the guest from the new one.
- Failing first: scenario `--pane` opens the real `ProjectView`. The guest fills the pane, survives pane → sheet → pane, and still follows dark mode afterwards.
- Verify: `scripts/sim-preview-e2e.sh --pane --embedded` on an iPhone and an iPad simulator

**1e. First IPA.** Orchestrator
- Run `scripts/build-device-ipa.sh v1.0+<next>` in the background **without** `heavy` (it queues itself). Check 50 GB free first. Publishing needs Evan's approval.
- Update "Live previews" in `work/dist/s15-retest.md`: the tag, "edit, then tap Refresh" for this build, `#if DEBUG` previews, project delete, and memory with a preview open.
- **Nothing waits for the device results.** If the ≤ 6 s bar or hosting fails there, stop and re-plan.

### Step 2: refresh and pause logic
**2a. Pure reducer.** `implement.hard`; review: `review.concurrency`
- New `ERK/Preview/PreviewSession.swift`, `reduce(State, Event) -> (State, [Effect])`, in the style of `GuestSession`.
  - Events: `opened(target, afterCrash)`, `closed`, `edited`, `debounceElapsed(revision)`, `picked`, `pauseTapped`, `resumeTapped`, `retryTapped`, `agentStarted`, `agentEnded`, `buildFinished(ticket, result)`, `drawn(ticket)`, `guestEnded(ticket, reason)`, `appTookOver`.
  - Effects: `startDebounce(revision)`, `cancelDebounce`, `build(ticket, target)`, `launch(ticket)`, `stopGuest`.
- New `ERK/Preview/PreviewChoice.swift`: the remembered pick per file, by name and then by index; first preview by default.
- Failing tests first, `PreviewSessionTests`, one per rule:
  - A burst of edits gives one build. An edit during a build discards that build unlaunched, and the newest edit builds next.
  - Build failed: the last good preview stays. Crashed: Retry rebuilds.
  - Paused: no builds, and "out of date" only after an edit. Resume builds only if something changed. A pick or file switch still builds. Closing resets pause.
  - Agent started: any in-flight build is discarded and nothing launches. Agent ended: exactly one build, or none if the user had paused.
  - Opened after a crash: paused, with no build until Resume.
  - Closed or app took over: a late `buildFinished` launches nothing.
- Verify: `swift test --filter 'PreviewSession|PreviewChoice'`

**2b. Driver.** `implement.hard`; review: `review.concurrency`, together with 2a
- New `ERK/Preview/PreviewDriver.swift` (`@MainActor @Observable`) runs the effects. It takes `any Clock<Duration>`, `PreviewBuilding`, `PreviewLaunching` and `save: () -> Bool`.
- It saves before every build and doesn't build if the save failed.
- New `PreviewCrashMarker`: a file written before each preview build and removed after it. Found at launch, it means previews start paused.
- Failing tests first, `PreviewDriverTests`, with a manual clock and fakes: nothing builds before 1.5 s; save happens before build; a failed save stops the build; the marker survives only an unfinished build; a busy compiler is retried.
- Verify: `swift test --filter 'PreviewDriver|PreviewCrashMarker'`

### Step 3: build arbitration
**3a. Build slot.** `implement.hard`; review: `review.concurrency`
- New `ERK/Build/BuildSlot.swift`, an actor: `acquire(.foreground | .preview)`. Foreground (Run, tests, agent) waits for a preview build. Foreground against foreground is still `.busy`. A preview never takes a held slot or jumps a waiting foreground build.
- Failing tests first, `BuildSlotTests`: each rule above, plus a cancelled waiter frees its place and two waiters give one winner and one `.busy`.
- Verify: `swift test --filter BuildSlot`

**3b. Wiring.** `implement.hard`; review: `review.concurrency`, together with 3a
- `App/BuildService.swift`: `BuildSlot` replaces `isBuilding`. `ToolchainLock` stays for the Lab and the SDK installer.
- `App/ProjectBuildModel.swift`: `buildPreview(...)` leaves `state`, `lastOutcome`, `notice` and launch eligibility alone, so Run stays enabled. It passes on `needsRestart`.
- Run sends `appTookOver` first, then builds. So does any other full-screen launch (run link, Open App intent).
- Failing first: scenario `--arbitration`. Run during a preview build succeeds, gets the cover, and the preview never launches; a tests build does the same.
- Verify: `scripts/sim-preview-e2e.sh --arbitration --embedded`

### Step 4: no black gap
`implement.hard`; review: `review.concurrency`
- `GuestLauncher.capturePreviewStill()` uses `OnDemandShot` **while the build runs**, so it adds no wait. With no still (timeout, or blank as maps and Metal may be), show a system-background placeholder, never black.
- `GuestPreviewMain` prints a "drawn" line after its first committed frame. The host reads it from `output.log`. The stub runtime counts first scene as drawn.
- New `App/Preview/PreviewStillCover.swift` sits above `GuestContainer` until `drawn`, the guest ends, or a named timeout. It passes no touches to the old picture.
- Failing first: `--relaunch --embedded` with `preview-gap.py` asserting **no black frames**, which fails today at about 1.9 s. Also a unit test that the generated main has the marker.
- Verify: `scripts/sim-preview-e2e.sh --relaunch --embedded`, then watch the recording

### Step 5: connect the editor and the agent
`implement.hard`; review: `review.concurrency`
- `ProjectEditorModel`: a `sourceRevision` that goes up on typing, file add/rename/delete/reorder, asset changes, `reload()`, and Build Settings or Packages closing.
- `AgentChatSession`: `isWorking` stays true through `finish()`, the final launch and any steer that starts another turn. `AgentChatRegistry.isAnyWorking` covers other projects, which share the compiler and the guest.
- `ProjectView`: owns the driver, sends events, and closes the preview when the screen goes away. The Refresh button goes.
- Failing first: scenario `--session`, on the real editor with the scripted agent:
  - five quick edits give one launch;
  - an agent turn with a build and an app check gives no preview launch during it and one after it;
  - killing the host mid-build and reopening keeps the text and starts paused.
- Verify: `scripts/sim-preview-e2e.sh --session --embedded`, then `scripts/sim-agent-chat-e2e.sh` and `sim-agent-steer-e2e.sh`
- **Needs Q1 answered.**

### Step 6: UI
`implement.design`; review: `review`, plus the orchestrator checking every screenshot against the HIG
- Files: `App/Preview/PreviewPane.swift`, `PreviewHeader.swift`, `PreviewStates.swift`; scenes in `UIDemo.swift`.
- Header: preview menu and pause toggle with "Paused · out of date". States: building (spinner over the still), live, failed, crashed with Retry, no previews. Plus "Paused while the agent works" and the after-crash message with Resume.
- Failed: tapping the summary shows the preview's errors in the Issues panel; tapping an error jumps to the line. Until then the panel keeps the last Run's results, so it doesn't flicker while typing.
- iPhone: keep the cursor visible above the medium sheet and the keyboard.
- VoiceOver labels, Dynamic Type to AX5, Reduce Motion. No tests for styling.
- New `scripts/sim-preview-screens.sh <udid>`, copied from `sim-agent-check-screens.sh`: every state in light and dark, plus AX5, on iPhone and iPad. Start from the missing scenes.
- **Needs Q2 and Q3 answered.**

### Step 7: integration gate
Orchestrator dispatches it. Check load first and defer full runs above about 30. Wrap long Xcode builds in `heavy`, in the background.
1. `cd host/EditRunKit && swift test`
2. `cd host && xcodegen generate`, then the simulator build in `docs/building.md` §7b
3. `scripts/sim-preview-e2e.sh`: default, `--stress`, `--arbitration`, and with `--embedded`: `--inline`, `--pane`, `--relaunch`, `--timing` (≤ 3 s), `--session`
4. `scripts/spike/preview-crash-sweep.sh 900`: 0 host crashes. Keep the output this time.
5. `scripts/sim-tests-e2e.sh` and `scripts/sim-e2e.sh`
6. Final review of the whole branch (`review`; fix P0/P1 and anything a real user can hit). Then a second IPA and the full retest list, with the Refresh wording removed.
7. Shut down only simulators this work booted, uninstall the guests, delete scratch DerivedData and recordings.

### Risks
- **An unknown third compiler crash** still takes the app down. Saving and starting paused limit the damage; they don't prevent it.
- **iPhone typing:** the keyboard may cover a medium sheet, so the preview may not be visible while typing. Check this in 1d, before step 6 builds on it.
- **`.inspector` with a live guest** is untested here. 1d settles it.
- **Moving the guest between pane and sheet** may stop appearance and rotation updates. 1d tests appearance; rotation is a device check.
- **Cold first build** took 33–38 s on the simulator. Run pressed during it now waits instead of failing, and shows "Compiling".
- **Device unknowns:** signing and launch time, memory with a guest always live, and whether the guest captures itself fast enough.
- **Known gap, not planned:** a preview in an inactive `#if` branch, or with an `@available` newer than the target, still fails with an error in generated code. Proposed follow-up.

### Assumptions (orchestrator-accepted 2026-12-15)
- A pause the user set wins over the end-of-turn refresh.
- "Agent works" includes waiting for an answer, because the editor is locked then too. It also includes an agent running in another project.
- "After a host crash" means a crash during a preview build.

### Open questions for Evan (all answered 2026-12-15: recommendations accepted)
1. **The agent's turn ends by launching the app, with a preview open. Which wins?** Recommended: skip the app launch and refresh the preview. Blocks step 5.
2. **iPhone: what happens to the preview sheet when another sheet opens, such as the agent?** Recommended: it hides and comes back afterwards, with the session and pause kept. Blocks step 6.
3. **iPhone: where do a failed preview's errors show?** Recommended: list them inside the sheet; tapping one jumps the editor to the line. Blocks step 6.
