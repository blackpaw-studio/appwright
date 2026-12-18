# Plan: AgentKit step 1 (Appwright side)

Spec: `docs/specs/2026-12-17-shared-agent-package.md`. If this plan and the spec disagree, the spec wins. Ouroboros's plan for steps 2–3 is `docs/plans/2026-12-17-agentkit-ouroboros.md`.

**Scope change from Ouroboros (2026-12-17):**
- Ouroboros owns `ToolPolicy` and `StrictToolCheck`. Step 1 adopts them as delivered (S8).
- Appwright owns `AgentIdentity` and `AgentPromptConfig`. Their shapes are the first milestone (M1).

## Ground rules

**Repos and branches**
- Appwright work happens on `feat/agentkit-split`, in the worktree `~/.leo/state/worktrees/appwright-agentkit-split` (`git worktree add <wt> -b feat/agentkit-split main`). Main is never touched.
- AgentKit lives at `~/.leo/agents/agentkit-swift`, branch `main`, local only.

**Nothing leaves the machine.** No push, no tag, no publish, no GitHub repo.

**Heavy runs**
- Check the load average first. Full suites and builds run in the background under `heavy`.
- `build-device-ipa.sh` queues itself, so never wrap it in `heavy`.
- Clean up afterwards: simulators by UDID, DerivedData under `<wt>/work/build`, the IPA and xcarchive, scratch clones.

**Steps and review**
- Every mechanical step starts from "targeted suite green before, green after". Every behaviour step starts from a failing test.
- Review bar: P0/P1, or anything a user or a realistic workload can hit. Lower findings are recorded as accepted risks.

## Spec deviations (all four APPROVED by the orchestrator, 2026-12-18)

1. **GuestFrameworks moves to AgentKit.**
   - The spec keeps it in EditRunKit, but `AgentPrompt.swift:50-53` is its only consumer from the moving set.
   - It is a pure data enum of 51 lines.
   - The alternative is to inject its text through `AgentPromptConfig`. That risks EvalRunner and tests silently using a prompt without it.
2. **The `AgentActivityModel` target moves into agentkit-swift as a second product.**
   - Five moving files import it.
   - If it stayed in EditRunKit's package, AgentKit would depend on that package while that package depends on AgentKit. SwiftPM rejects the cycle.
   - The app and the `OnDeviceSwiftActivity` widget then take that product from AgentKit.
3. **Pure dependencies of the listed types move with them.** All of these are pure, with no further dependency on staying code:
   - `Templates/` (3 files; `ProjectTemplate` needs them)
   - the Preview text helpers PreviewScanner, PreviewRewriter, PreviewRewrite, MacroTraps, GuestPreviewMain, SwiftLexemes and SwiftStringLiteral (needed by `PreviewSnapshot`)
   - all of `Runtime/GuestCrashReport.swift` (needed by `GuestCrashSummary`)
   - `StepShot` (needed by `AgentStepResult`)
   - `FileTTLCache` and `TextSlice`
   - the key types out of `AgentSettingsModel.swift`: `AgentKeyStoring`, `KeyCheck`, `KeyChecking`, `TestState` and `malformedKeyMessage`. The `AgentSettingsModel` class itself stays.
4. **The app's `struct AgentKit`** (`host/Sources/Agent/AgentKit.swift:7`) would shadow the module name. It becomes `AgentAssembly`; the implementer first checks the name is unused.

## Where things land (answers to Ouroboros's request 5)

| Item | Lands in |
|---|---|
| `BuildMode` test-folder constants (`testsFolder`, `testMainFileName`, `previewMainFileName`) | New AgentKit `enum ProjectLayout`. `BuildMode.*` forwards to it, so the `BuildMode` enum itself stays in EditRunKit. |
| `ActivityUpdateCoalescer` | AgentKit, `Agent/`. `isTerminal` becomes public, because `AgentBackgroundCoordinator` uses it. |
| `BackgroundPorts` (`BackgroundAvailability`, `AgentBackgroundNote`, `ActivityDismissal`, `NoBackgroundWork`, `BackgroundWorkAsserting`) | AgentKit, `Agent/` |
| `BackgroundIdentifiers` / `BackgroundDiagnostics` | AgentKit. `backgroundUnavailableNote` moves out of the coordinator into `BackgroundDiagnostics`. |
| `BuildArgs` | Stays in EditRunKit. `BuildArgs.swift` stays byte-identical, because the scripts read it by path. AgentKit gets the `PackageBuildEnvironment` + `moduleArguments` seam described in S4. |
| `TestRun` | Moves, with the `TestingLocating` protocol. `ProjectTestingLocator` (the only user of ToolchainLayout/BuildPlatform; one app call site) stays in EditRunKit. |

## Ordered steps

### S0. Preconditions and setup
*Orchestrator, low effort.*

1. Base is current main (no wait for build 58; orchestrator decision 2026-12-18). Record the base SHA. If main gains commits that touch moving files before merge, rebase the branch and re-sync agentkit-swift.
2. Create the Appwright worktree.
3. Symlink `<wt>/work/dist/ToolchainKit.xcframework` from main's `work/dist/`.
4. Baseline: run the targeted Agent suite in the worktree; it must be green.
5. Check the tools are present: `git filter-repo`, `gitleaks` 8.30.1, `xcodegen` 2.42.0.

### S1. Characterisation goldens
*Implement, medium. Appwright branch, EditRunKit only.*

- **Starts from:** each new test fails because its fixture is missing. Record the fixture with `GOLDEN_RECORD=1`, then rerun green.
- **Sanity check:** a temporary one-word edit to a tool description makes the test fail. Do not commit that edit.
- **Tool specs:** extend `Fixtures/tool-specs-golden.txt`.
  - One section per `webSearch × buildAvailable` combination (4 sections).
  - Each section lists every tool in order as `name|strict|description|schema`.
  - Update `ToolValidatorTests.theToolSpecsAreUnchanged` (currently line 359, which pins 14 lines and only `webSearch: true`).
- **Encoded requests:** new `Fixtures/tool-request-golden.json`, holding the encoded `tools` bytes for all 4 combinations from both `ClaudeRequest` and `OpenAIChatRequest`.
- **Prompt:** new `Fixtures/prompt-golden.txt`.
  - `AgentPrefix.current(...)` system text for the 4 combinations.
  - `AgentRunner.seed(...)` (AgentRunner.swift:794) with a fixed input.
  - `noImagesLine`.
- **Identity pins** (`AgentIdentityPinTests`): pin today's literals.
  - The `appwright` scheme and the `agent` host (AgentDeepLink.swift:6-7).
  - `studio.blackpaw.appwright.agent.` (BackgroundDiagnostics.swift:7).
  - The `AgentBackgroundNote` text.
  - The context-guard Logger subsystem.
  - The asset User-Agent (URLSessionAssetFetcher.swift:7).
  - The 7 Keychain service strings (host/Sources/Agent/KeychainKeyStore.swift:10-19).
- Commit.

### S2. M1: settings shapes (milestone)
*Implement, high.*

- **Starts from:** a failing `AgentIdentityTests` / `AgentPromptConfigTests` (the types don't exist yet).
- **New:** `Agent/Settings/AgentIdentity.swift` and `Agent/Settings/AgentPromptConfig.swift` in EditRunKit. They move to AgentKit unchanged in S5.

```swift
public struct AgentIdentity: Sendable, Equatable {
  public var appName = "Appwright"
  public var linkScheme = "appwright"; public var linkHost = "agent"
  public var backgroundTaskFallbackPrefix = "studio.blackpaw.appwright.agent." // runtime still derives from bundle ID
  public var logSubsystem = "studio.blackpaw.appwright"
  public var webUserAgent = "Appwright/1 (+https://github.com/blackpaw-studio/appwright)"
  public var keychainServicePrefix = "studio.blackpaw.appwright"
  public func keychainService(_ name: String) -> String   // "\(prefix).\(name)"
  public init(...)                                          // all defaulted
}
public struct AgentPromptConfig: Sendable {
  public var system: @Sendable (_ webSearch: Bool, _ build: AgentPrompt.BuildContext) -> String = AgentPrompt.system
  public var buildUnavailableNote = AgentPrompt.buildUnavailableNote
  public var noImagesLine = AgentRunner.noImagesLine
  public var seedLead = "Build this iOS app:"
  public init(...)
}
```

- **Tests:** the defaults equal S1's pins, and `keychainService` reproduces all 7 strings.
- **Milestone M1:** commit. The orchestrator sends Ouroboros the SHA and the two declarations.
- `ToolPolicy` gets no slot yet.

### S3. Wire identity and prompt
*Implement, high.*

- **Starts from:** failing tests that inject a non-default identity or prompt into each consumer:
  - `AgentDeepLink`, `AgentDeepLinkRouter`, `AgentNotificationPolicy`
  - `BackgroundIdentifiers.prefix`
  - `AgentBackgroundNote.text`
  - `URLSessionAssetFetcher` (the header it sends)
  - `AgentRunner.seed` (lead)
  - `AgentPrefix.current(…, prompt:)`
- **Mechanism:** each consumer takes `identity:` or `prompt:` by init or parameter, defaulting to `AgentIdentity()` / `AgentPromptConfig()`. No new globals.
  - The context-guard logger becomes an instance built from `identity.logSubsystem`.
  - `AgentChat.init` and `AgentRunner.init` gain `identity:` and `prompt:` with defaults, so the ~22 test call sites stay unchanged.
  - App-side `KeychainKeyStore` statics call `AgentIdentity().keychainService(...)`.
  - `RunLink` passes Appwright's identity.
- **Not driven by identity:** the `add_package` description ("Appwright downloads it"). It belongs to the tool list, which is golden-pinned. Noted as a follow-up for Ouroboros.
- **Verify:** S1 goldens and pins are green (no behaviour change), plus the targeted Agent and RunLink suites.

### S4. Pre-move cuts, still one module
*Implement.hard, high.*

- **Starts from:** suite green before, green after. Each cut is its own commit, verified with a targeted filter.

**Package-build seam**
- AgentKit-side `PackageBuildEnvironment` holds triple, sdk, resourceDir, moduleCachePath, compilerID and sdkVersion.
- `PackageBuildPlan` and `PackageBuildRunner` take it plus a `moduleArguments` closure. EditRunKit passes `BuildArgs.module`.
- Carry over the `noSources` error, which `PackageBuildPlanTests:186` expects.
- `BuildArgs.swift` is untouched.

**Layout**
- `ProjectLayout` constants (see the table above). `BuildMode` forwards to them.
- `ProjectStore.snapshotSources(mode:)` (ProjectStore.swift:360) takes an `includeTests:`-style value. Read the body first; staying callers derive it from `BuildMode`.

**Testing**
- `ProjectTestingLocator` moves to an EditRunKit file outside `Testing/`.

**File splits**
- `GuestStepDriver.swift`: lines 1–38 (`AgentStepStatus`, `AgentStepResult`, `StepShot`) go to their own file.
- `BuildReuse.swift`: `SourceDigest` goes to its own file.
- `KeyScreenBacking.swift`: the protocol and `ProviderKeyBacking` move; `AnthropicKeyBacking` and `BraveKeyBacking` stay.
- `AgentSettingsModel.swift`: the key types go to `Agent/Settings/AgentKeys.swift`.

**GuestLaunchRecord**
- Its `Outcome` inits from `GuestSession.ExitReason` / `LaunchPreflight.Result` move into a staying extension file.
- Redaction goes through a new `SecretRedacting` protocol. `CertificateRedactor` conforms in EditRunKit.

**Access control and naming**
- Rename the app's `struct AgentKit` to `AgentAssembly`.
- Add an explicit `public init` to `KeyScreenSpec`. `GitHubTokenModel.swift:66` uses its memberwise init.
- Make internals that staying code uses public:
  - `ProjectStore.bundlePrefix`, `.bundleID`, `.validName`, `.validateFileName`
  - `PackageURL.isOwner`, `.isRepo`
  - `ProjectNotes.fileName`
  - `AssetName.isPlainName`
  - `BraveSearchClient.isWellFormed`
  - `PackageManagerError.describing`
  - `AgentSnapshotStore.rollBack(to:)`
  - `AgentStepStatus.guestStatuses`
  - `GzipCRC32`
  - `ActivityUpdateCoalescer.isTerminal`
  - `AgentActivityMapping.truncated`
  - `BackgroundDiagnostics.line`
  - The compiler will find any others in S6.

**Review 1:** `review` dispatch on `main...HEAD` (S1–S4) at the bar.

### S5. Create agentkit-swift with history
*Implement, high. Starts from: `swift build` of an empty package.*

**Manifest**
- `scripts/agentkit-manifest.sh` in a scratch dir, not committed, generates `docs/moved-files.txt`.
- Format: `old<TAB>new` for every moving source, test and fixture.
- Sources use `Sources/AgentKit/{Agent,Assets,Attachments,Web,Packages,Testing,Templates,Preview,Runtime,Project,Build,Support}/…`, mirroring today's folders. Root types go under `Project/`.
- Tests go under `Tests/AgentKitTests/…`, with `@testable import AgentKit`.
- Fixtures moved: `claude`, `Providers`, `Web`, `Packages`, `Testing`, `DocC`, `Images`, `tool-specs-golden.txt`, `tool-request-golden.json`, `prompt-golden.txt`, `thread-*.json`, `interrupted-first-request-thread.json`.
- Fixtures that stay: `Catalogs`, `CatalogOracle`, `GuestNotify`, `SDKIndex`.

**Tests that stay in EditRunKitTests**, adding `import AgentKit`:
- `DesignGuideCatalogSyncTests`, which reads Appwright's `host/Resources/DesignGuide/index.json`
- `BackgroundPermittedIdentifiersTests`
- `AgentBackgroundCoordinatorTests`
- Any `#filePath` test whose target file stays. Check `ClaudeRequestGoldenTests` and `GuestCrashReportTests` by what they read.
- Mixed test files are split.

**History**
1. In the scratchpad: `git clone --no-local --no-tags --single-branch -b main <repo> hist`.
2. Check: `git tag` is empty, and `git merge-base --is-ancestor 4797d7d HEAD` fails. That keeps `private-history` out.
3. Build a keep-list of current paths plus each file's old names (`git log --follow --name-only --format=`).
4. Run `git filter-repo` with:
   - `--paths-from-file keep.txt`
   - `--path-rename host/EditRunKit/Sources/EditRunKit/:Sources/AgentKit/` and the matching Tests rename
   - `--email-callback 'return b"706048+evandcoleman@users.noreply.github.com"'` (Appwright's public commits already use this GitHub noreply address; this also maps the one `admin@…local` VM commit)
   - a `--message-callback` that drops trailer lines containing an address
   - `--prune-empty always`
5. Move the result to `~/.leo/agents/agentkit-swift`. Set repo-local `user.name "Evan Coleman"` and `user.email "706048+evandcoleman@users.noreply.github.com"`, the same identity as Appwright's public history.

**Sync commit**
- `git mv` the files into the manifest layout.
- Copy the S4-branch content of every manifest file over them.
- Commit "sync from Appwright feat/agentkit-split @<sha>".

**Package**
- `Package.swift`: tools 6.0; platforms iOS 17 and macOS 14; `.swiftLanguageMode(.v5)` on every target.
- Products: `AgentKit` and `AgentActivityModel`.
- Dependencies: SwiftSoup `exact: "2.14.5"`.
- `AgentKitTests` with `resources: [.copy("Fixtures")]`.
- Commit `Package.resolved`.

**Hygiene files**
- `LICENSE` (AGPL v3, copied from Appwright).
- `NOTICE` with the SwiftSoup entry, plus `third-party-licenses/SwiftSoup-LICENSE`.
- Short `README.md`: what it is, AGPL-3.0-only, how apps inject the settings. No address.
- `.gitleaksignore` regenerated for this history.
- `.git/hooks/pre-push`: Appwright's gitleaks hook, plus a check that rejects any `%ae`/`%ce` in the range other than `706048+evandcoleman@users.noreply.github.com`.
- `docs/moved-files.txt`, which also answers Ouroboros's request 1.

**Verify**
- `swift test` in agentkit-swift is green.
- `gitleaks git --redact --no-banner .` (full history) is clean.
- `git log --all --format='%ae%n%ce' | sort -u` prints only `706048+evandcoleman@users.noreply.github.com`.
- `git grep -nE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[a-z]{2,}' $(git rev-list --all)` is clean or limited to listed non-address false positives.
- `rg -n 'private-history|4797d7d'` returns nothing.

### S6. Move Appwright onto AgentKit
*Implement, high. Starts from: `swift build` failing after the manifest files are deleted.*

**Delete** every manifest file from `host/EditRunKit`, including the `AgentActivityModel` target.

**`host/EditRunKit/Package.swift`**
- `.package(path: "/Users/evan/.leo/agents/agentkit-swift")`. Absolute, so it resolves from any worktree.
- EditRunKit and its tests depend on `.product(name: "AgentKit", package: "agentkit-swift")`.
- Drop SwiftSoup, the `AgentActivityModel` product and target, then refresh `Package.resolved`.

**`host/project.yml`**
- Add an `AgentKit` local package at the same absolute path.
- The app target gets `package: AgentKit` (product `AgentKit`) and `product: AgentActivityModel` from AgentKit, replacing EditRunKit's.
- `OnDeviceSwiftActivity` gets its `AgentActivityModel` from AgentKit too.

**Imports**
- Add explicit `import AgentKit` where the compiler asks: EditRunKit sources, app sources, EditRunKitTests.
- No `@_exported`.

**`scripts/gen-design-guide-catalog.py:9`**
- The output becomes `$AGENTKIT_DIR/Sources/AgentKit/Agent/DesignGuideTopics.generated.swift`, with default `~/.leo/agents/agentkit-swift`.
- The input stays Appwright's `index.json`. `DesignGuideCatalogSyncTests` stays in Appwright as the drift guard.

**Verify**
- `swift build`, then a targeted `swift test`, in `host/EditRunKit`.
- `cd host && xcodegen generate`.
- `rg -n '@_exported' host` is empty.
- The scripts that read `BuildArgs.swift` by path pass: `scripts/sdk-index` `test_frontend_kit.py` and `test_toolchain_check.py`, run with that directory's existing test runner.

**Milestone M2:** both suites green and both repos committed. The orchestrator sends Ouroboros the agentkit-swift SHA, so they can cut `options/general` and deliver `ToolPolicy`.

### S7. Review 2
*`review`, high.*

- Covers the agentkit-swift sync commit onward, and the Appwright `S4-tip...HEAD`.
- Focus: missed moves or dead duplicates against the manifest, access-control widening limited to the S4 list or compiler-forced, and project.yml wiring.
- One re-review only if a P0/P1 comes up, and only on the fix delta.

### S8. Adopt ToolPolicy
*Placeholder: waits for Ouroboros's commit. Implement, high.*

- **Input:** Ouroboros's `ToolPolicy` / `StrictToolCheck` shape and commit, on a branch in agentkit-swift. Merge it into local `main` as is; no shape changes from our side.
- **Starts from:** a failing test, `ToolPolicyGoldenTests.defaultPolicyReproducesGolden`. For each of the 4 combinations:
  - `ToolPolicy()` applied to `AgentTools.specs(...)`, encoded through `ClaudeRequest` and `OpenAIChatRequest`, equals `tool-request-golden.json` byte for byte;
  - the spec lines equal `tool-specs-golden.txt`.
- **Wire:**
  - `AgentPrefix.current(…, policy:)`, with the policy filtering after `strictToolPriority`.
  - `AgentChat` and `AgentRunner` take `policy:` with a default.
  - Screening and staleness read the policy. Defaults are no-ops, so the S1 goldens stay unchanged.
- **App-side test** in EditRunKitTests: `StrictToolCheck.problems(for: <Appwright's policy>)` is empty.
- **Verify:** both targeted suites green.
- **Review:** `review` on the S8 delta.

### S9. Gate
*Implement, medium. Runs in the background; load check first.*

1. Full `swift test`: `heavy swift test` in `host/EditRunKit`, and `swift test` in agentkit-swift.
2. `scripts/sdk-e2e.sh` under `heavy`.
   - Prerequisite: `downloads/Xcode_27.2.xip` is missing. Check `df -h /System/Volumes/Data` first (stop below 50 GB free), then use `XIP_URL` with `with-apple-cookie`.
   - If neither works, stop and report.
3. IPA: from `<wt>`, run `scripts/build-device-ipa.sh v0.0+1`.
   - The tag only names the output; nothing is tagged or uploaded.
   - Check that `work/dist/*.ipa` exists and passes `check-ipa-signable.sh`. Then delete the IPA and xcarchive.
4. Live smoke: **one** run, after the orchestrator's go.
   - Debug simulator build from `<wt>`. Create a dedicated simulator, install, and write its UDID to `<wt>/work/sim-udid`. First confirm how `scripts/sim-agent-live.sh` finds the app and the UDID.
   - Look up the Anthropic key's item name with `op item list --vault Olympus`; never reveal it.
   - Run:
     ```
     AGENT_API_KEY="op://Olympus/<item>/credential" op run -- scripts/sim-agent-live.sh "a counter" "make the number bigger" claude-haiku-5-5
     ```
     then `scripts/agent-live-verdict.py`.
   - On failure: no rerun. Report.
5. Hygiene re-run on agentkit-swift: gitleaks over full history, the email checks, and the Appwright pre-push gitleaks over `main..feat/agentkit-split` without pushing (`gitleaks git --log-opts="main..HEAD"`).
6. Cleanup: delete and shut down the simulator by UDID, remove `<wt>/work/build`, remove the scratch clone and any downloaded xip.

### S10. Hand-off
*Orchestrator.*

- Report both SHAs and the gate results. Nothing is pushed.
- Ouroboros reviews agentkit-swift.
- Merging Appwright's branch waits for the first push batch; per the spec, the URL dependency at an exact tag goes in that batch.

## Risks
- **The cross-module access sweep is wide.** 56 staying files and about 151 app files gain `import AgentKit`. S4 does the access-control work while everything is still one module, so S6 is mostly imports.
- **History fidelity.** Files whose old names weren't captured lose their early history. That is accepted, and the manifest records it.
- **Absolute path dependency.** It is fine on a branch. It must become a URL at an exact tag before merge.
- **`Package.resolved` churn** in both `host/EditRunKit` and `host/`. Commit both.
