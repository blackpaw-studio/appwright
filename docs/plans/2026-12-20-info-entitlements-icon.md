# Plan: per-project Info.plist, entitlements and app icon (#7)

Spec: `docs/specs/2026-12-20-info-entitlements-icon.md` (source of truth). Start from `main` after #19 merges. Line numbers below are from `feat/issue-19-localization`. `ERK` = `host/EditRunKit/Sources/EditRunKit`, `ERKT` = `host/EditRunKit/Tests/EditRunKitTests`, `H` = `host/Sources`.

## Findings that shape the plan

1. **The spec's "no agentkit-swift change" doesn't hold (Q1).** AgentKit 0.3.0 accepts only `*.swift` at the project root: `ProjectStore.validateFileName` (`ProjectStore.swift:477`) and `AgentTools.isValidFileName` (`AgentTools.swift:543`). `write_file("Info.plist")` is refused before Appwright sees it. Checkpoints (`AgentSnapshotStore`) don't copy other root files, so Undo would not revert them. Step 7 is a small agentkit PR and tag; only steps 7 and 8 and import-replace need it.
2. **Prompt text can stay in Appwright.** `AgentPromptConfig.system` is a closure that `AgentChat` accepts. `AgentChatSession.swift:154` doesn't pass one today.
3. **The on-device signer can embed entitlements.** `ZSigner.adhocSignMachOAtPath:bundleId:entitlementData:` (`vendor/LiveContainer/ZSign/zsign.mm:287`) needs no certificate and writes both the XML and DER slots. Appwright's wrapper (`LCRuntimeHost.m:32`) is simulator-only and passes empty data. `SignPolicy` only decides re-signing for Run and doesn't change. Limits found by reading the code:
   - The DER writer asserts on dates, data and reals, and mishandles integers (0 underflows its loop). Allow only booleans, strings, arrays and dictionaries.
   - It uses a global log (`ZLog::logs`), so an export must not sign while Run is signing.
4. **What the signers do**, from their current GitHub source, not tested on a device:
   - SideStore's AltSign reads the embedded entitlements and maps only App Groups and Inter-App Audio to App ID features. **Game Center isn't mapped**, so the spec's "likely kept" is doubtful.
   - SideStore's fallback registers the group as `<group>.<TEAMID>`. AltStore lists the final IDs in the `ALTAppGroups` Info.plist key. An app that hardcodes `group.x` may get a nil container.
   - Feather merges the app's entitlements only when **Merge Entitlements** is on, and it is off by default. I found no such option in ksign, so test with Feather.
5. **Root files are never resources today.** Only `Assets/` is bundled, so exclusion holds by construction. The exception is best-effort import, which turns a repo's `AppIcon.png` into an asset.

## Design decisions

- **Export matches the saved build for Info.plist.** The build's raw project plist is stored in `SnapshotStamp` as an optional field, so old sidecars still decode. "Export anyway" on a stale build then ships what was built.
- **Entitlements and icon are read live at export**, as the icon is today. They don't change the build, so they don't mark it stale. Info.plist joins `InputsDigest` only when present, so existing digests don't change.
- **Names live in EditRunKit** (`ProjectRootFile`). AgentKit gets a generic, opt-in list, like its existing `reservedFileNames`.

## Order

```
1 gate build ──────────────► GATE (Evan's device) ──► 9 entitlements export UI
2 root files ─┬─ 3 plist merge ──┬─ 6 Info screen (Info part) ─┐
              ├─ 4 icon ─────────┤                             ├─ 10 E2E, docs, integration
              └─ 5 import/share ─┘                             │
7 agentkit PR + tag ──► 8 agent wiring, import-replace ────────┘
```

- Step 1 creates `ProjectRootFile`, so step 2 starts from its commit, not from the gate result.
- 3, 4, 5 and 7 can run in parallel in separate worktrees after 2. Steps 3 and 4 both touch `ExportModel.swift` and `BuildService.swift`: merge 3 first.
- Nothing except 9 waits for the gate.

---

## 1. Device gate for entitlements (`implement.hard`, high)

**Files**
- `ERK/Support/ProjectRootFile.swift` (new): `enum ProjectRootFile: String, CaseIterable { case infoPlist = "Info.plist", entitlements = "App.entitlements", appIcon = "AppIcon.png" }`, each with a `maxBytes`, plus `ProjectStore.readRootFile(_:in:) throws -> Data?`. It refuses links and non-regular files (use `ConfinedFile`).
- `ERK/Build/EntitlementsPolicy.swift` (new): `static func plan(_ data: Data) throws -> EntitlementsPlan`, with `kept: Data?` (canonical XML) and `dropped: [(key, reason)]`. Drops `get-task-allow`, `platform-application`, `com.apple.private.*` and keys with unsupported value types.
- `ERK/Build/IPAExporter.swift`: new optional `entitlements: Data?` and `sign: @Sendable (_ copy: URL, _ bundleID: String, _ entitlements: Data) throws -> Void`. It copies the executable to a per-export temporary file, signs the copy, swaps that archive entry and always removes the copy. With no entitlements the path is unchanged.
- `H/Runtime/LCRuntimeHost.{h,m}`: a new `adhocSignAtPath:bundleId:entitlements:` for device and simulator. `LCRuntimeBridge.swift`: one lock shared by Run and export signing.
- `H/UI/ExportModel.swift:130`: read the file, apply the policy, pass the closure.
- `ERK/Support/Zip/SourceArchive.swift`, `ERK/Import/{ImportPlan,ImportMapper,ProjectImporter}.swift`: carry `App.entitlements` in Share Source zips, so the probe projects can be imported.
- `samples/entitlements-probe/` (new): two project zips, below.

**Failing tests first**
- `EntitlementsPolicyTests`: a denied key is dropped with a reason; App Groups survive; integer and date values are dropped; a non-dictionary fails.
- `IPAExporterTests`: with entitlements, the archived executable is the signed copy and the source is untouched; a failing signer leaves no `.ipa` or temporary file; without entitlements the signer is never called.
- `ImportRoundTripTests`: `App.entitlements` survives share, then import.

**Verify**
- `cd host/EditRunKit && swift test --filter 'EntitlementsPolicy|IPAExporter|ImportRoundTrip'`
- Extend `scripts/sim-export-e2e.sh`: on the exported executable, `codesign -d --entitlements - --xml` shows the App Group and `codesign --verify` passes. This also covers ZSign growing the signature space. **Don't cut a device build until it passes.**

**Probe apps** (separate, because an ungranted key can make Feather's install fail and hide the App Groups result)

| Project | Entitlements |
|---|---|
| Probe A | `com.apple.security.application-groups` = `group.studio.blackpaw.probe`, `com.apple.developer.game-center` |
| Probe B | Probe A's keys plus `com.apple.developer.healthkit` (expected to be dropped) |

Each app shows:
- the entitlements in its `embedded.mobileprovision`
- `ALTAppGroups`
- whether `containerURL` resolves for the raw group ID, for `<group>.<TEAMID>` and for each `ALTAppGroups` entry
- a counter saved in the first group that resolves

**Dev build:** `scripts/build-device-ipa.sh <X.Y.Z> --dev`, in the background and without an outer `heavy`. The orchestrator runs `publish.sh` after Evan approves the exact command. With no `App.entitlements` file nothing changes, so this step can merge to `main` before the gate result.

**Checklist for Evan** (append to `work/dist/s15-retest.md`)
1. Update to the Dev build. Import Probe A and Probe B, and Run each once.
2. Export Probe A, install with SideStore, open it and take a screenshot. Reopen it: the counter must rise.
3. Repeat with Probe B.
4. Install Probe A with Feather, **Merge Entitlements on**. Repeat with Probe B and note any install error.
5. Export and install an ordinary app through SideStore, as a regression check.

**Result**

| Outcome | Action |
|---|---|
| **Pass:** Probe A's App Group container opens and its counter persists with at least one signer, and step 5 works | Do step 9. Write its keep/drop list from what was observed. |
| **Partial:** only one signer works | Do step 9; the note names the signer and the setting it needs. |
| **Probe B fails to install with either signer** | Not a gate failure. Step 9 warns that ungranted keys can block installation. |
| **Fail:** no container with either signer | First compare `codesign -d` on the exact IPA with the probe's screen. If the entitlements are embedded, stop. |

**Fallback on fail:** remove the signing hook and skip step 9 and the entitlements parts of 5, 6 and 8. Record the finding on #7 (posting needs Evan's approval) and in `docs/roadmap.md`. Info.plist and icon ship as planned.

## 2. Root file access (`implement`, medium)

**Files:** `ERK/Support/ProjectRootFile.swift`: add `writeRootFile`, `deleteRootFile` (atomic, size-capped) and `rootFiles(in:)`.

**Failing tests:** `ProjectRootFileTests`: binary data round-trips; an oversized file and a symlink are refused; a missing file reads as nil; the project's Swift file list is unaffected.

**Verify:** `swift test --filter ProjectRootFile`

## 3. Info.plist merge, Run and Export (`implement.hard`, high)

**Files**
- `ERK/Build/InfoPlistMerge.swift` (new):
  - `parse(_ data: Data) throws(InfoPlistError) -> ProjectInfoPlist`; the error carries `line` and `reason`
  - `merge(generated:project:) throws(InfoPlistError) -> (plist: [String: Any], warnings: [Diagnostic])`
- `H/GuestPackager.swift:62,78`: `package` takes the project plist and passes the merged dictionary on.
- `ERK/Build/GuestBundleAssembler.swift`: only set `CFBundleLocalizations` when the project didn't.
- `ERK/Build/ExportPlist.swift`: build the export values, apply the project's keys through the same merge, then fill in host usage strings only where a key is missing. `"1.0"` and the project name become defaults.
- `H/BuildService.swift`: read and validate the file **before compiling**; a bad plist returns `compileFailed` with a diagnostic. Add merge warnings to `diagnostics` and the log.
- `ERK/Build/{BuildInputs+Project,InputsDigest}.swift`, `ERK/Runtime/SnapshotStamp.swift`, `H/UI/ExportModel.swift`: as in the design decisions.

**Line numbers:** take the line from the parser's error for malformed XML, and find the `<key>` line for a wrong-typed protected key. Reject binary and old-style plists, because the file must be XML text.

**Failing tests**
- `InfoPlistMergeTests`: a project key wins; each protected key keeps Appwright's value and gives one warning; a wrong-typed protected key fails with its line; malformed XML fails with its line; a non-dictionary root fails.
- `ExportPlistTests`: the project's usage string wins and host strings fill the gaps; custom display name and version survive; no project plist gives today's output.
- `InputsDigestTests`: adding or editing Info.plist changes the digest; a project without one keeps its current digest (pin one recorded value).

**Verify:** `swift test --filter 'InfoPlistMerge|ExportPlist|InputsDigest|BuildInputsProject|GuestBundleAssembler'`, then a simulator build.

## 4. App icon (`implement.design` for UI, `implement` for logic)

**Files**
- `ERK/Icon/AppIconImage.swift` (new, ImageIO/CoreGraphics so it runs in `swift test`):
  - `normalize(_ data: Data) throws -> (png: Data, warnings: [Warning])`: applies photo orientation, centre-crops, scales to 1024, flattens onto white, converts to sRGB
  - `validate(_:)`: readable and square
  - `resized(_:to:)`
  - Check pixel dimensions before decoding, so a huge image can't exhaust memory.
- `H/UI/ProjectIconLoader.swift` (new): injected; caches by project, modification date and size.
- `H/UI/AppIconView.swift`: optional image, falling back to symbol and tint. `AppIconRenderer.swift`: use the image for `pngData` and `writePNG`.
- `H/UI/EditIconSheet.swift`: **Choose Image** (Photos or Files), crop preview, under-1024 warning, **Remove**. Files are written only on Save.
- Call sites: `AppsHomeView.swift:82,137`, `ProjectListView.swift:518`, `AddToHomeScreenSheet.swift:60,171`, `ExportToStoreSheet.swift:77`, `ExportModel.swift:130`. `ERK/RunLink/BuiltAppCatalog.swift`: `BuiltApp` needs enough to find the image.
- `H/BuildService.swift`: a bad `AppIcon.png` adds a build-log warning and never fails the build.

**Failing tests:** `AppIconImageTests`: a wide image keeps its centre; a small one is upscaled with a warning; transparent pixels become white with no alpha; a rotated photo comes out upright; garbage and oversized dimensions are refused; a non-square file fails `validate`.

**Verify:** `swift test --filter AppIconImage`, then the icon screenshots in step 10.

## 5. Import and Share Source (`implement`, high)

**Files:** `ERK/Import/{ImportSkipCounter,ImportMapper,ImportMapper+BestEffort,ImportPlan,ImportReport,ImportReport+Text,ProjectImporter}.swift`, `ERK/Import/XcodeTargetSettings.swift` (new), `ERK/Support/Zip/SourceArchive.swift`, `H/UI/Import/ImportReportSheet.swift`.

- **Share Source:** carry all three files, validated and size-capped. No manifest bump.
- **Which Info.plist:** there is no pbxproj handling today. Read `INFOPLIST_FILE` from the first application target (pbxproj is an old-style plist, which `PropertyListSerialization` reads). If that fails, use the shallowest `Info.plist` outside test and extension folders.
- **Entitlements:** the first `*.entitlements` in path order, as the spec says.
- **Icon:** the largest image in `AppIcon.appiconset`, normalized by step 4. Until 4 merges, copy the bytes behind an injected closure.
- Filter protected keys and any value containing `$(`, including nested ones. Convert to XML.
- A repo-root `AppIcon.png` becomes the icon, not an asset.
- `ImportReport` gains `carried` files and `droppedKeys` (file, key, reason). Files that were carried no longer count as skipped.

**Failing tests:** extend `ImportMapperBestEffortTests` (the app target's plist is chosen over an extension's; `$(…)` and protected keys are dropped and reported; the largest icon wins), `ImportMapperShareSourceTests`, `ImportRoundTripTests` and `SourceArchiveTests` (three files round-trip; a symlink is refused).

**Verify:** `swift test --filter 'Import|SourceArchive'`

## 6. Info & Entitlements screen and editor access (`implement.design`, high)

**Files**
- `ERK/Build/InfoPlistDocument.swift` and `EntitlementsDocument.swift` (new): pure edits (`settingUsage(_:for:)`, `settingOrientations`, `settingMarketingVersion`, `settingAppGroups`, `settingGameCenter`) that keep every key they don't model. Removing the last key deletes the file.
- `H/UI/Project/InfoEntitlementsView.swift` (new), following `BuildSettingsView` (`SheetStack`, `isLocked`, `isEmbedded`).
- `H/UI/Project/ProjectSettingsSheet.swift:18`: new `Screen` case, row and destination.
- `H/UI/ProjectEditorModel.swift:179,250,321,344`: `select`, `flush`, `load` and `open(_ diagnostic:)` accept the two text root files, so a plist error opens at its line. `H/UI/ProjectView.swift:290`: list them when present. No Swift highlighting for XML.
- "Open in editor" creates an empty dictionary file when none exists. Parse errors show the banner and disable the form, so a broken file is never overwritten.

Ship the Info part first. The Entitlements section goes in only after the gate passes.

**Failing tests:** `InfoPlistDocumentTests`, `EntitlementsDocumentTests`: unmodeled keys survive an edit; clearing a usage string removes its key; a malformed file can't be edited; an invalid App Group ID is refused.

**Verify:** `swift test --filter 'InfoPlistDocument|EntitlementsDocument'`, then the step 10 screenshots.

## 7. agentkit-swift PR and tag (`implement`, high; needs Q1)

From 0.3.0, additive, so 0.4.0:
- `ProjectStore(…, rootFiles: [RootFile] = [])`, where `RootFile` has a name, a size cap and `isAgentEditable`. An empty default leaves other apps unchanged.
- `read_file`, `write_file`, `edit_file`, `delete_file` and `grep_files` accept enabled text root files. `list_files` lists all three and marks `AppIcon.png` as the app icon, not editable. Tool count and `strictToolNames` don't change.
- `AgentSnapshotStore` saves and restores the root files, including their absence. Older checkpoints leave them alone.

**Failing tests:** write, edit and delete work when enabled and are refused by default; traversal and case variants are refused; Undo restores and removes the file; an old checkpoint doesn't touch it.

**Verify:** `swift test`, `scripts/check-layering.sh` and the #19 catalog and lint scripts. Tagging needs Evan's approval.

## 8. Agent wiring and import-replace (`implement`, medium; after 7)

- Bump the pin in `host/EditRunKit/Package.swift`, `host/project.yml` and both `Package.resolved` files. Pass `rootFiles` at `H/App.swift:91` and check every other `ProjectStore(root:)`, including `BuildService`.
- `ERK/Agent/AppwrightPrompt.swift` (new): `AgentPrompt.system(…)` plus one paragraph on the three files, the protected keys and what takes effect only after export. Pass it through `H/Agent/AgentChatSession.swift:154` and check that the eval path uses it too. If entitlements ship, include the App Group ID renaming.
- `ERK/Import/ProjectImporter+Replace.swift`: replace Info.plist and entitlements, now that the checkpoint covers them. Keep `AppIcon.png`, because a replace keeps the project's icon.

**Failing tests:** `AppwrightPromptTests` (names each file and protected key); `ProjectImportReplaceTests` (both files are swapped; an injected failure restores the originals).

**Verify:** `swift test --filter 'AppwrightPrompt|ProjectImportReplace'`, `scripts/sim-agent-e2e.sh` with a scripted `write_file("Info.plist")`. No live API run without asking.

## 9. Entitlements on export, user-facing (`implement.design`, medium; after the gate passes)

- `EntitlementsPolicy`: add `signerNote(for key:)`, based on the gate's results.
- `H/UI/ExportToStoreSheet.swift` and `ERK/Build/ExportFlow.swift`: list kept, likely dropped and removed entitlements. A malformed `App.entitlements` stops the export and names the line.
- `H/BuildService.swift`: one info note per project in the Run log saying entitlements apply only after export.
- Add the Entitlements section to the step 6 screen.

**Failing tests:** `EntitlementsPolicyTests` (note per key, unknown keys count as likely dropped), `ExportFlowTests` (a malformed file blocks export with its message).

## 10. E2E, screenshots, docs, integration (`implement`, medium)

**E2E:** extend `H/ExportE2E.swift` and `scripts/sim-export-e2e.sh`. Keep the current project as the no-files case and add one with all three files:
- Run: the guest reports its custom display name from `Bundle.main.infoDictionary`
- Export: merged keys present, protected keys unchanged, custom usage string wins, host strings fill the rest
- icon PNGs at 120, 180, 152 and 167 px match the custom image's colour; none of the three source files is in the bundle as a resource (check for `App.entitlements` and `AppIcon.png`)
- a malformed plist fails the build with file and line

**Screenshots** (light, dark, AX5; inspect each before posting):

| Script | Scenes |
|---|---|
| `sim-info-entitlements-screens.sh` (new) | `info-entitlements`, `-empty`, `-error`, `-locked` |
| `sim-home-screens.sh` | `edit-icon-image`, `edit-icon-crop`, `edit-icon-small`, home grid and project list with an image icon |
| `sim-home-shortcuts-screens.sh` | Add to Home Screen with an image icon |
| `sim-export-screens.sh` | `export-entitlements` |
| `sim-import-screens.sh` | report with carried files and dropped keys |

**Docs:** README, `docs/roadmap.md`, and the retest list (export plus SideStore install, icon on the home screen, custom display name).

**Integration gate:** full `swift test`, `scripts/l10n/{sync.sh,lint.py,check-infoplist.py}`, all E2E scripts through `heavy`, then `review` for the whole diff and `review.security` for steps 1, 2 and 5.

## Overlap with other branches

- **#19, user-facing text:** `GuestBundleAssembler`, `IPAExporter`, `ExportFlow`, `ImportReport`, `ImportReport+Text`, `ImportMapper`, `ImportPlan`, `ProjectImporter`, `ProjectImporter+Replace`, `AppIconView`, `EditIconSheet`, `AddToHomeScreenSheet`, `AppsHomeView`, `ExportToStoreSheet`, `ImportReportSheet`, `BuildSettingsView`, `ProjectSettingsSheet`, `project.yml` and the `sim-*-screens.sh` scripts.
- **New text under #19's rules:** `String(localized:bundle: .module)` in EditRunKit; `Text(verbatim:)` for file names, plist keys and group IDs; line numbers as `String(n)`; whole sentences. Build errors reach both the user and the model, so they use the audience split. Prompt text stays plain English.
- **#17:** `build-device-ipa.sh` and `package-toolchain.sh`. This plan only runs them.

## Risks

- ZSign is C++ running in-process on user input. The type allowlist, size cap and working on a copy are the protection; keep them even if the DER writer is fixed later.
- Signer behaviour comes from current source and can change. The export note should say "likely".
- `PropertyListSerialization` drops XML comments and reorders keys, so an edit in the screen loses hand-written comments. Values are kept.
- A project can set `LC*` keys that LiveContainer may read from the guest's plist. Check in step 3; if any affect Run, treat them as protected.
- The host's Info.plist and entitlements files don't change, so `EntitlementsGuardTests` must stay green untouched.

## Settled questions (2026-12-22)

1. **agentkit-swift 0.4.0:** approved by Evan. Step 7 doesn't depend on step 2, so it can start right away from 0.3.0.
2. **Renamed App Group IDs:** add a line to the export note and the agent prompt, worded from the gate result.
3. **`INFOPLIST_KEY_*` build settings** (`GENERATE_INFOPLIST_FILE` projects): follow-up. The import report says no Info.plist was found.
4. **Agent and image icons:** the agent sees `AppIcon.png` but can't write it. The prompt says the image overrides `set_app_icon`.

## Carried from the agentkit 0.4.0 review (for steps 2 and 8)

- AgentKit's root-file read/write/delete methods aren't public. Appwright uses its own helpers from step 2.
- Every `ProjectStore` that takes or restores checkpoints must get `rootFiles`, the importer's especially. One built without them silently omits these files.
- `list_files` calls a non-editable file "managed by the app", so the Appwright prompt must say that `AppIcon.png` is the app icon.
- `folderFiles(…)` snapshots don't cover root files. Import-replace must write them itself, inside the `takeNext`/`rollBack` checkpoint.

## MFi accessories (Evan, 2026-12-22; for steps 3, 8 and 10)

- A project must be able to set `UISupportedExternalAccessoryProtocols` itself. Appwright's own Info.plist never lists vendor protocols.
- ExternalAccessory reads the key in-process from `Bundle.main`, which is the guest's bundle inside Appwright. In the simulator the framework accepts a protocol declared that way. A device test with an OBDLink MX+ is pending.
- So this key also works in Run, unlike TCC and background keys. The docs and the agent prompt should say so once the device test passes.
- Step 10: check that the merged guest plist carries the key.
