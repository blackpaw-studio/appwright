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
