# Plan: Localization groundwork (#19)

Spec: `docs/specs/2026-12-22-localization.md`, which wins on conflict. Save this as `docs/plans/2026-12-22-localization.md`.
Repos: **AK** = `~/.leo/agents/agentkit-swift`, **AW** = Appwright. The spec branch is one commit behind `main` (f41bc5a), so rebase it first.

## Settled while planning
I tested these in throwaway projects on Xcode 27.2 / Swift 6.4.2. None of it has run in the real app or on a simulator.

| Question | Result |
|---|---|
| Does `swift test` on macOS compile `.xcstrings`? | **Yes, plurals included.** Plural assertions can be exact; the spec's fallback isn't needed. |
| Xcode's pseudolanguages via `-AppleLanguages`? | **No.** Xcode passes `-NSDoubleLocalizedStrings YES`, `-NSAccentuateLocalizedStrings YES`, `-NSSurroundLocalizedStrings YES`. All three garble catalog plurals (`%#@value@`) and also mark strings missing from the catalog, so they can't prove coverage. |
| Alternative | Generate an `en-XA` language (`⟦…⟧`) from the catalogs, compile it with `xcstringstool`, copy the `.lproj` into the built app, launch with `-AppleLanguages "(en-XA)"`. Worked in a macOS `.app`, plurals included. |
| Package strings when the app lacks the language | **They stay English.** The main bundle must have the language too. |
| Forcing English for the model | A `LocalizedStringResource` with `locale = en` returns English while the UI is in another language. |
| `knownRegions` | XcodeGen 2.42 derives it from catalog languages and adds `Base`/`en`. Contributors only rerun `xcodegen generate`. |
| Catalog updates from CLI builds | `xcstringstool sync` with the build's `.stringsdata`. The file must be named after its table (`Localizable.xcstrings`), or every key is marked stale. |
| Integers in localized strings | **They gain grouping**: `HTTP 4,040`, `65,536 bytes`. See rule 4. |

## Conversion rules (put in every implementer brief)
1. **Public API types stay `String`.** Localize where the text is built: `String(localized: "…", bundle: .module)` in packages, no `bundle:` in the app target. This keeps 0.3.0 source-compatible.
2. **SwiftUI literals:** no change in the app target. In packages, use `Text("…", bundle: .module)`, or `String(localized:bundle:)` for initializers without a bundle parameter.
3. **User data** becomes `Text(verbatim:)`. A `String` localized at its source keeps `Text(x)` with a trailing `// l10n: <source type>`. The lint accepts only these two forms; the inline marker is the spec's allowlist and avoids merge conflicts.
4. **Numbers that aren't counts** (HTTP status, port, line, build number, turn cap) are interpolated as `String(n)`. Counts stay `Int` so plurals work. Where a count can reach 1,000, compare the English output with today's.
5. **Whole sentences only.** Replace joins such as `count(…) + " answered"`, `"Final check: " + label` and `"Remove \(spec.titleNoun)"` (`KeyScreen.swift`) with one key per sentence.
6. **Plurals** are catalog variations with `one`/`other`. A zero case like "Empty" stays a code branch.
7. **Text for both user and model** goes through the audience split (A1). Model-only text isn't touched.
8. **English wording doesn't change.** Report copy problems; don't fix them here.

## Order
```
S (spike) ─┐
A1 → A2, A3 (parallel) → A4 → GATE 1: merge + tag 0.3.0
                                 → H0 → H1..H5 (parallel) → H6 → GATE 2: merge → release → GATE 3: reply on #19
```

---

## S. Spike: simulator mechanics (medium; throwaway branch)
Starts now, in parallel with A1. Output: `notes/l10n-spike.md`.

1. Inject `en-XA.lproj` into the built simulator `Appwright.app` and one nested package `.bundle`, `simctl install`, launch with `-AppleLanguages "(en-XA)"`. Expect `⟦…⟧` from both. If install rejects the modified app, re-sign it ad hoc.
2. Confirm that resource bundles of package products are embedded in the app **and** in `AppwrightActivity.appex`.
3. List which SwiftUI initializers accept `LocalizedStringResource` at iOS 17 (`Button`, `Label`, `navigationTitle`, `Toggle`, `Section`, `accessibilityLabel`). If in doubt, rule 2's `String(localized:)` always works.
4. Confirm that `xcodebuild` and plain `swift build` emit `.stringsdata` for package targets, and record the paths.

**If step 1 fails:** use `-NSSurroundLocalizedStrings YES` for the sweep, accept garbled plurals there, and rely on the sync check for catalog coverage.

---

## A. agentkit-swift 0.3.0

### A1. Foundation (high; serial)
**Files:** `Package.swift`, `Sources/{AgentKit,AgentKitUI,AgentActivityModel}/Resources/Localizable.xcstrings`, `Sources/AgentKit/Support/TextAudience.swift`, `scripts/l10n-{sync.sh,lint.py}`, `scripts/tests/`.

1. Add `defaultLocalization: "en"` and `resources: [.process("Resources")]` on the three targets.
   - **Spec deviation:** AgentActivityModel needs a third catalog. Its `Phase.label` is used by the widget, and the target can't see AgentKit's bundle.
2. Audience split:
   ```swift
   public enum TextAudience: Sendable { case user, model }
   extension LocalizedStringResource { public func string(for: TextAudience) -> String } // .model sets locale = en
   public protocol AudienceDescribing: LocalizedError { func description(for: TextAudience) -> String }
   extension AudienceDescribing { public var errorDescription: String? { description(for: .user) } }
   extension Error { public func message(for: TextAudience) -> String } // falls back to localizedDescription
   ```
   Nested errors must pass the audience down. `String(localized:locale:)` is not a substitute; as I understand it, its `locale` only affects formatting.
   - **Failing test first:** `.model` returns English for a key with another translation, using a test-only catalog in the test target.
3. `l10n-sync.sh [--check]`: build, sync the catalogs from `.stringsdata`; `--check` works on a copy and fails on any difference or stale key.
4. `l10n-lint.py`, with fixture tests that must fail first. It flags:
   - non-literal arguments to `Text`, `Label`, `Button`, `navigationTitle`, `accessibilityLabel/Hint/Value`, `alert`, etc. without rule 3's forms
   - localized calls in a package without `bundle:`
   - hand-built plurals (`== 1 ? "`) outside an explicit list of model-facing files

   Run it on the current tree and record the violation count. That is the red state for A2 and A3.

**Verify:** `swift test`, `scripts/check-layering.sh`, `python3 -I -m unittest discover -s scripts/tests`.

### A2. AgentKit core + AgentActivityModel (high)
**Owns:** `Sources/AgentKit/**`, `Sources/AgentActivityModel/**`, `Tests/AgentKitTests/**`.

1. **Classify before editing.** For each type with user-visible text, grep its callers and commit the table to `docs/localization.md`:

| Class | Known members | Action |
|---|---|---|
| UI only | `AgentRunPresentation`, `AgentLogPresentation` rows, `AgentStepFeed`, `AgentAccessoryStatus`, `AgentActivityMapping`, `AgentNotificationPolicy`, `ChatCostTotal`, `RowStatus`, `KeyScreenRules`, `AgentChatError.swift`, `Phase.label` | Localize |
| Both | Errors caught in `ProjectToolExecutor.swift:195,206`, `AgentTools.swift:387,438`, `AssetOrganizer.swift:85`, `AssetDownloader.swift:159`: project store, notes, build settings, assets, attachments. Check packages and `GuestCrashReport` too | Audience split |
| Model or log only | Spec §3 files, `AgentRunFiles`, `ScreenshotResult`, `PageSlicer`, templates, E2E verdicts | Leave English |

   `AgentLogPresentation` has no model-facing callers: only AgentKitUI, the eval view and a demo use it. It is safe to localize.
2. **Split `AgentFormat`.** `count(_:_:)` and `usage(_:)` serve both the UI and the English run log (`AgentRunFiles.swift:46-77`). Keep them for logs and add localized versions for UI callers.
3. **Failing tests first:**
   - plurals at 1 and 2 for errors, questions, requests, models and bytes
   - for each "both" error, the tool result is `.model` text and `errorDescription` is `.user` text
4. Convert UI-only types, then split the "both" types and switch the model call sites to `message(for: .model)`.
5. **Persisted text:** `.apiError(String)` and `.pausedForNetwork(detail:)` store rendered text, so saved chats keep the language they were written in. Accept this and document it. Don't change the stored format.

**Verify:** `swift test --filter AgentKitTests`; lint clean for these paths.

### A3. AgentKitUI (medium)
**Owns:** `Sources/AgentKitUI/**`, `Tests/AgentKitUITests/**`, `Tests/AgentKitUIHostTests/**`. About 80 literals and 55 variable sites.

1. Start from the lint's failure list for this directory.
2. Largest files: `AgentChatHistory`, `AgentChatView`, `AgentChatList` (plural at :135), `AgentReviewSection`, `AgentChatInputBar`.
3. Joined strings to rewrite: `AgentFileCard.swift:167`, `AgentQuestionCards.swift:140`.
4. Needs A2's localized count helpers. Agree on the names up front, or land A2 step 2 first.

**Verify:** `swift test --filter AgentKitUI`; lint clean.

### A4. Integrate (medium)
1. Run `l10n-sync.sh`, author the plural variations, then `--check`.
2. Update the README install snippet to 0.3.0 and finish `docs/localization.md`.
3. Full `swift test`, then a fresh-context review. Focus: did any model-facing text change?

### GATE 1 (needs approval; run by the orchestrator, not a dispatch)
Merge the PR and push tag `0.3.0`. AW starts from the tag and never commits a path dependency.

---

## H. Appwright host

### H0. Foundation (high; serial)
**Files:** `host/project.yml`, `host/EditRunKit/Package.swift`, both `Package.resolved`, new catalogs, `scripts/l10n/*`.

1. **Baseline first:** capture the English screen sweep from current `main`.
2. Pin 0.2.0 → 0.3.0 in all four files. This also brings in 0.2.1 (`AgentChatFeatures.undo`; the host passes `.all`). Diff the agent scenes after the bump alone, using `scripts/sim-agentkit-ui-parity.sh`.
3. `project.yml`: `developmentLanguage: en`, `LOCALIZATION_PREFERS_STRING_CATALOGS: YES`, `SWIFT_EMIT_LOC_STRINGS: YES`.
4. Create the catalogs:

| Catalog | Target | Notes |
|---|---|---|
| `host/Resources/Localizable.xcstrings` | app | |
| `EditRunKit/Sources/EditRunKit/Resources/Localizable.xcstrings` | EditRunKit | plus `defaultLocalization` and `resources` |
| `host/ActivityUI/Activity.xcstrings` | app + widget | Separate table, because both targets compile `ActivityUI` and a second `Localizable` would collide in the app |
| `host/Resources/InfoPlist.xcstrings` | app | 14 usage strings |
| `host/LiveProcess/InfoPlist.xcstrings` | LiveProcess | Add to its `sources`; its local-network text differs from the app's |
| `host/Resources/AppShortcuts.xcstrings` | app | Shortcut phrase |

5. Copy AK's lint and sync scripts to `scripts/l10n/` and extend sync to `xcodebuild` output. Add a check that `InfoPlist.xcstrings` keys and English values match `project.yml`.
6. Write `scripts/l10n/pseudo-inject.sh <App.app>` from the spike result.
7. Add an optional `EXTRA_LAUNCH_ARGS` to the `sim-*-screens.sh` scripts and the parity script.
8. Convert UI components used across the H2–H5 boundaries now, so parallel work can't break callers. Grep to find them; start with `SettingsRow`, `SheetCloseButton`, `SDKParts`. Keep `BuildReport.count` until H6.

**Verify:** simulator build under `heavy`; `cd host/EditRunKit && swift test`; an unmodified English scene matches the baseline.

### Rules for H1–H5
- Each starts from the lint's failure list for its own paths and ends with that list empty.
- **No one edits the app's `Localizable.xcstrings`.** Hand back plurals as an xcstrings-shaped JSON fragment; H6 merges them. H1 owns EditRunKit's catalog.
- `UIDemo*`, `*Demo.swift` and stub content stands in for user data, so it stays verbatim.
- `*E2E.swift` and probes are out of scope.

### H1. EditRunKit (high)
**Owns:** `host/EditRunKit/**`. About 175 string lines.

1. **Failing tests first:** plurals in `SDKChoices.swift:25`, `ImportReport.swift:85`, `ImportReport+Text.swift:29`; `.model` text for errors that reach a build message (`SDKProblem`, `GuestBundleAssembler`, `CatalogError`, `BuildArgs`, package errors).
2. Convert `SDKProblem`, `StoreCopy`, `GuestNotifyError` (check whether guests see it), `WelcomeFlow`, `WhatsNew`, the import and certificate errors, and `AgentBackgroundCoordinator`.
3. **Trap:** `scripts/check-xcstrings-oracle.sh` compiles `StringsCatalogCompiler.swift` alone with `swiftc`, so `bundle: .module` breaks it. Move `CatalogError`'s `errorDescription` to its own file.
4. **Trap:** `BuildArgs.swift` and `SDKCatalog.swift` are parsed by `scripts/sdk-index`. Change only message text there.
5. Guest notification text stays verbatim.

**Verify:** `swift test`; `scripts/check-xcstrings-oracle.sh`; `python3 -I -m unittest discover -s scripts/sdk-index -p 'test_*.py'`.

### H2. Host services, widget, intents (high)
**Owns:** `host/Sources/*.swift` (non-E2E), `Sources/{Agent,Background,Diagnostics,Preview,Runtime,SDK,Intents}`, `ActivityUI`, `OnDeviceSwiftActivity`, the InfoPlist and AppShortcuts catalogs.

1. **Main model leak:** `BuildOutcome.message` (`BuildService.swift:28`) feeds both the UI notice and the agent, via `AgentBuildAdapter` and `AgentTestAdapter`. Both adapters also pass `model.notice`.
   - Add an optional `modelMessage: String?`; the type is `Codable`, so old saved outcomes still decode.
   - Give `notice` an English counterpart, and make the adapters read only the English values.
2. `AgentAppCheckRunner` detail strings go to the model: leave them English.
3. `BuildService.swift:468`: check whether the summary is a log line or UI before converting.
4. Localize `GuestLauncher` errors, `PreviewStates`, `PreviewHeader`, key store errors, and the `ActivityUI` strings (`tableName: "Activity"`).
5. Intent titles are already `LocalizedStringResource`; confirm they are extracted and add the phrase to `AppShortcuts.xcstrings`.
6. `LiveBackgroundAdapters.swift:92` needs no change: the text is localized in AK's `AgentNotificationPolicy`.

**Verify:** simulator build; `scripts/sim-agent-e2e.sh`, `scripts/sim-agent-activity-screens.sh`.

### H3. UI subfolders (medium)
**Owns:** `Sources/UI/{Settings,SDK,Import,Project,Welcome,WhatsNew}`. Largest: `SDKVersionView`, `CustomServerView`, `BuildSettingsView`, `SigningRuntimeView`, `SettingsRootView`.
- `KeyScreen` builds sentences from `spec.titleNoun`; give each key spec full sentences (rule 5).
- `IncomingP12Presenter.swift:78` is a UIKit alert and needs `String(localized:)`.

**Verify:** `sim-settings-screens.sh`, `sim-sdk-screens.sh`, `sim-import-screens.sh`, `sim-welcome-screens.sh`, `sim-whats-new-screens.sh`, limited to affected scenes.

### H4. UI top level, A–D (medium)
**Owns:** `Sources/UI/[A-D]*.swift`, except `AgentEvalView` and `DiagnosticsView` (H6). Plurals: `AssetsSheet.swift:266,399`, `CheckpointsSheet.swift:117`, `BuildContract.swift`.
**Verify:** `sim-home-screens.sh`, `sim-assets-screens.sh`, `sim-assets-folders-screens.sh`, `sim-crash-screens.sh`.

### H5. UI top level, E–Z (medium)
**Owns:** `Sources/UI/[E-Z]*.swift`. Plurals: `FileListView.swift:143`, `ProjectListView.swift:264`, `ProjectBuildModel+Building.swift:42`.
- `PreviewE2E+PaneUI.swift` finds buttons by the English labels "Show Preview", "Agent…" and "Preview errors". It runs in English, so leave it and don't change those labels.

**Verify:** `sim-packages-screens.sh`, `sim-export-screens.sh`, `sim-notifications-screens.sh`, `sim-preview-screens.sh`.

### H6. Integrate and prove (high; serial)
1. Merge H1–H5, delete `BuildReport.count`, merge the plural fragments, sync, then `--check`.
2. Developer screens (`AgentEvalView`, `DiagnosticsView`, `LabView`, background spike, framework probe): follow the answer to question 1.
3. **Pseudo sweep:** inject `en-XA`, run every `sim-*-screens.sh` in light mode, inspect every image. Any text outside `⟦⟧` is a defect unless it is user data or on the English list. Repeat a few dense scenes with `-NSDoubleLocalizedStrings YES` to check for clipping.
4. **Model-leak check:** run `sim-agent-e2e.sh`, `sim-agent-chat-e2e.sh` and `sim-agent-steps-e2e.sh` under `en-XA`, then search the recorded requests and tool results for `⟦`. Expect none. UI assertions may fail in this mode; only the search counts.
5. **English unchanged:** full sweep, pixel-diffed against H0's baseline; full `swift test`; `sim-e2e.sh`, `sim-preview-e2e.sh` and the agent E2E scripts in English.
6. Build a device IPA with `scripts/build-device-ipa.sh` (no outer `heavy`; it queues itself). Confirm the new resource bundles are inside and `check-ipa-signable.sh` passes.
7. Write `docs/translating.md`:
   - how to add a language in the catalog editor; leave placeholders and product names alone
   - run `xcodegen generate` afterwards; never edit the project file
   - which strings live in agentkit-swift, and that they **stay English until Appwright's own catalog has the language**
   - how to check with `-AppleLanguages "(zh-Hans)"`
8. Add the lint and sync check to the Tests section of `docs/building.md`. AW has no CI workflow, so they run at the merge gate.
9. Fresh-context review.

**Load:** steps 3 and 5 are the heavy runs. Load was about 55 while I was planning, above the ~30 limit, so run them at the gate, split across two simulators at most.

### GATE 2: merge, then release (needs approval)
### GATE 3: reply on #19 (text approved separately)

---

## Risks
| Risk | Mitigation |
|---|---|
| Translated text reaches the model and degrades the agent | Audience split, A2's caller table, H6 step 4 |
| System errors (`URLError`, file errors) are already in the device language and reach the model | Existing behavior; out of scope, record in the PR |
| English output changes through number grouping | Rule 4, existing tests, pixel diff |
| `Bundle.module` traps if its bundle is missing | Spike step 2, IPA check, one `scripts/sdk-e2e.sh` run for the CLI |
| Exported apps' usage strings | Export reads the unlocalized `infoDictionary`, so they stay English as today |
| The lint is syntactic and misses text hidden behind a variable | The pseudo sweep covers swept screens; unswept ones rely on review |

## Open questions
1. **Are the hidden developer screens in scope?** Eval, Lab, diagnostics and background spike hold roughly 100 string lines. The spec doesn't exempt them, and `settings-lab` and the eval scenes are swept. I recommend exempting them as intentionally English, which needs a one-line spec change and Evan's OK. Without it, H6 converts them.
2. **Spec wording to correct** (no decision needed): the pseudolanguage mechanism, the third AgentKit catalog, and the `swift test` fallback, which is now moot.
