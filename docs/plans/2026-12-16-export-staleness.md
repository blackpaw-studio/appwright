# Plan: Export IPA staleness guard

Spec: `2026-12-16-export-staleness.md` (wins on conflict). Branch from `fix/export-ipa-copy`; keep its `StoreCopy` strings. Paths: `K` = `host/EditRunKit/Sources/EditRunKit`, `T` = `host/EditRunKit/Tests/EditRunKitTests`, `H` = `host/Sources`.

## Findings that change the approach
1. **`build(launch: false)` does not install.** Only `GuestLauncher.launch*` calls `GuestInstaller.install` (`GuestLauncher.swift:277`), so the snapshot would stay old. Step 5 adds install without launch.
2. **`plan.digestSalt` can't be used.** Step keys include `env.compilerID` and the SDK (`PackageBuildPlan.swift:228-231`). Digest the pins in `Packages.resolved` instead.
3. **The digest must describe what was compiled.** Edits can land mid-build, so compute it in the pipeline from the source snapshot, carry it on `GuestPackage`, and write it at install.
4. `.xcstrings` and folder assets all live in `Assets/`; `ProjectAssetStore.list()` returns them by relative path. `Tests/` is excluded.
5. The host app has no unit test target, so digest, sidecar and sheet logic go in EditRunKit.
6. Name and icon are applied at export, so they are not digest inputs.

## Step 1: `InputsDigest` (pure)
- New `K/Build/InputsDigest.swift`:
  - `BuildInputs { bundleID, settings: BuildSettings, sources: [File], assets: [File], pins: [PackagesResolved.Pin] }`
  - `File { name: String; load: @Sendable () throws -> Data }` is the injected provider. Live loaders use `.mappedIfSafe`.
  - `InputsDigest.compute(_:) throws -> String`
- Length-prefix every field and tag and count each section. Keep `fileOrder` for sources; sort assets and pins.
- Feed settings as named fields. A setting added later is fed only when non-default, so a host update doesn't mark every export stale.
- An unreadable file throws; never skip it as `SourceDigest`'s caller does.
- **Failing tests first**, `T/Build/InputsDigestTests.swift`:
  - same inputs match
  - each of these changes it: source bytes, source order, asset bytes, asset rename (`a/x.png` to `b/x.png`), each build setting, bundle ID, pin tag or commit
  - moving bytes between a name and its contents, or between sections, changes it
  - asset and pin enumeration order doesn't matter
  - a throwing loader propagates

## Step 2: read inputs from a project
- New `K/Build/BuildInputs+Project.swift`: `ProjectStore.buildInputs(for: Project, sources: [URL]? = nil) throws -> BuildInputs`. Nil `sources` reads project files in `fileOrder`; the pipeline passes its snapshot URLs.
- Pins come from `PackagesResolved.load(from:)`; no package cache or SDK needed.
- **Failing tests**, `T/Build/BuildInputsProjectTests.swift`, on a temp `ProjectStore`:
  - snapshot and live reads of an unchanged project match
  - editing a source, a nested asset or an `.xcstrings` changes the digest
  - editing `Tests/`, the name or the icon doesn't

## Step 3: sidecar beside the snapshot
- New `K/Runtime/SnapshotStamp.swift`: `SnapshotStamp: Codable, Equatable, Sendable { inputsDigest: String?; buildNumber: Int; builtAt: Date }`.
- `GuestInstaller.install(app:bundleId:stamp: SnapshotStamp? = nil)` passes it to `snapshotPristine`. `PristineApp` gains `stamp: SnapshotStamp?`.
- Two paths can't be swapped in one operation, so order the writes: clone to temp, **remove the old sidecar**, swap the `.app`, write `Pristine/<bundleId>.json` with `.atomic`. A crash in between leaves no sidecar, which reads as unknown.
- `pristine()` drops the stamp if it is missing, corrupt, a symlink, or its `buildNumber` differs from the snapshot's `CFBundleVersion`.
- A failed sidecar write is logged and doesn't fail the install.
- `removePristine` deletes the sidecar even when the `.app` is gone.
- **Migration:** nothing to run. Old snapshots have no sidecar, so they show "Build N", no date, unknown. The next install writes one.
- **Failing tests**, extend `T/Runtime/GuestInstallerPristineTests.swift`: round trip; reinstall replaces; reinstall without a stamp clears; mismatched build number, corrupt JSON and symlink give nil; uninstall removes it.

## Step 4: record the stamp in the build
- `H/GuestPackager.swift`: `GuestPackage` gains `var stamp: SnapshotStamp?` (optional, so saved outcomes decode).
- `H/BuildService.swift`: for `.app` mode, compute the digest from the snapshot `sources` **just before** `GuestPackager().package`. An asset edited during packaging then reads as changed, never as up to date. On a throw, log it and set `inputsDigest` to nil. Set `guest.stamp` on success.
- `H/Runtime/GuestLauncher.swift:277`: pass `stamp: guest.stamp`. Tests and preview installs pass none.
- No unit test (wiring); the e2e in step 8 covers it.

## Step 5: install without launching
- `GuestLauncher.installWithoutLaunching(guest:projectID:) throws`: on the main actor with no suspension between checks and install. Refuse when `claims.isRemoving`, `claims.hasPendingLaunch(for:)` or `runningProjectID == projectID`.
- `ProjectBuilding` (`H/UI/BuildContract.swift`) gains `rebuildForExport(_ project: Project, onPhase:) async -> ExportRebuildResult` (`.installed` or `.failed(String)`), implemented in `ProjectBuildModel+Building.swift` and `StubProjectBuilder`:
  1. `build(projectID:launch: false, onPhase:)`
  2. On success, `markLaunched(build:)`, so a later `launchLastBuild()` from an agent turn can't open this build.
  3. If the task was cancelled, stop before installing.
  4. `installWithoutLaunching`.
- Failure text:
  - nil outcome: "Restart the app to build again." if `needsRestart`, otherwise "Another build is running. Try again when it finishes." (also for `.busy`)
  - compile errors: "The build failed with N errors. Fix them in the project, then try again."
  - `.sdkMissing`: own user-facing line; the existing message is addressed to the agent
  - anything else: `outcome.message`

## Step 6: sheet state machine (pure)
- New `K/Build/ExportFlow.swift`:
  - `ExportFreshness { checking, upToDate, changed, unknown }`, with `static func compare(recorded: String?, current: String?)`; either nil gives `.unknown`
  - `ExportFlow { build: (number, date)?, freshness, activity }`, where `activity` is `idle, rebuilding(String), rebuildFailed(String), exporting, exportFailed(String), ready(URL)`
  - events go through `reduce`; `primary` and `secondary` actions are derived

| State | Line | Primary | Secondary |
|---|---|---|---|
| checking | Build N · date | Export (disabled) | none |
| up to date | Build N · date | Export | none |
| changed | + "You've made changes since this build" | Rebuild & Export | Export Build N |
| unknown | Build N, date only if recorded | Export Build N | Rebuild & Export |
| no snapshot | existing "Build this app again…" | Rebuild & Export | none |
| rebuilding | phase text | progress (disabled) | none |
| rebuild failed | error text | Rebuild & Export | Export Build N |

- **Failing tests**, `T/Build/ExportFlowTests.swift`: every row; unknown never yields an up-to-date claim; a failed rebuild keeps the old build exportable; rebuild success moves to exporting; events after cancel are ignored; double taps are ignored.

## Step 7: model and sheet
- `H/UI/ExportModel.swift`: own an `ExportFlow`, with injected closures `inspect`, `rebuild`, `perform`.
  - `inspect` awaits `env.builder.flushPendingEdits?()`, reloads the project from `env.store` (Build Settings writes there, not to the editor's copy), then reads `pristine()` and computes the digest off the main actor.
  - Rebuild & Export runs `rebuild`, then `inspect`, then `perform`.
  - `cancel()` on dismiss: a compile can't be interrupted, so it finishes, but nothing is installed or exported.
- `H/UI/ExportToStoreSheet.swift`: run `inspect` in `.task`; add the build line under the summary with `.relative(presentation: .named)`; render buttons from `primary` and `secondary`. New strings go in `StoreCopy`, tested in `StoreCopyTests`.
- `ExportDemo` and `UIDemo`: add scenes `export-sheet-changed`, `-unknown`, `-rebuilding`, `-rebuild-failed`; add them to `isApps`, the `drive` switch and `scripts/sim-export-screens.sh`.

## Step 8: e2e
- Extend `H/ExportE2E.swift` and `scripts/sim-export-e2e.sh`. Assert in order: after Run, up to date; after a source edit, changed; after `rebuildForExport`, a higher build number, up to date, and no new launch; after deleting the sidecar, unknown.

## Verification
1. Per step: `cd host/EditRunKit && swift test --filter 'InputsDigest|BuildInputsProject|GuestInstaller|ExportFlow|StoreCopy'`
2. App build, in the background: `cd host && xcodegen generate && heavy xcodebuild -project OnDeviceSwift.xcodeproj -scheme OnDeviceSwift -sdk iphonesimulator -destination "id=$(cat ../work/sim-udid)" -derivedDataPath <existing DD> build`
3. Install the app on that simulator, then run `scripts/sim-export-e2e.sh` and `scripts/sim-export-screens.sh`. Inspect light, dark and AX5 shots before posting.
4. Merge gate: full `swift test` once, then a fresh-context review. Shut down the simulator if you booted it.

Commit after each step. Steps 1 and 3 are independent; 2 needs 1; 4 needs 2 and 3; 5 needs 4; 6 is independent; 7 needs 5 and 6.
