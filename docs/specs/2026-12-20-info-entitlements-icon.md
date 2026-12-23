# Per-project Info.plist, entitlements and app icon (#7)

Status: draft, 2026-12-20. Decisions are Evan's, from the Leo Chat brainstorm (Q1–Q4).

## Goal

Each project can carry its own Info.plist keys, entitlements and app icon. These take full effect in exported IPAs, and partial effect in Run, as described below. Request: [#7](https://github.com/blackpaw-studio/appwright/issues/7).

## Storage: three optional files at the project root

| File | Holds | Absent means |
|---|---|---|
| `Info.plist` | Extra and overriding keys only, as an XML plist dictionary | Today's generated plist |
| `App.entitlements` | An XML plist dictionary of entitlements | No entitlements (today) |
| `AppIcon.png` | Square image, PNG or JPEG data | The symbol + tint tile (today) |

- These are ordinary project files. They are editable in the code editor (Info.plist and App.entitlements as XML text), visible to the agent's file tools, and carried by zip/GitHub export and import. No `Project` change and no manifest version bump. AgentKit accepts only `*.swift` at the project root, so agent access and Undo need an additive, opt-in agentkit-swift 0.4.0 (approved by Evan 2026-12-22). The agent sees `AppIcon.png` but can't write it.
- The resource pipeline (s45 folder assets, package `Bundle.module`) must **exclude** these three files. They are never copied into the bundle as resources.
- New projects get none of them.

## Info.plist merge (Run and Export)

`effective = generated ⊕ project`. The project's keys win, except for protected keys.

- **Protected:** `CFBundleIdentifier`, `CFBundleExecutable`, `CFBundlePackageType`, `CFBundleSupportedPlatforms`, `MinimumOSVersion` (from Build Settings), `CFBundleVersion` (build number) and `CFBundleIcons`/`CFBundleIcons~ipad`/`CFBundleIconFiles` (from AppIcon.png). When the project sets one, Appwright's value is kept and the build log gets one warning per key.
- **Usage strings:** the project's `NS*UsageDescription` values replace the host-copied ones on export. Host-copied strings remain the fallback for keys the project doesn't set.
- **Everything else is the project's to set**, including `CFBundleDisplayName`, `CFBundleShortVersionString`, orientations, launch screen, ATS and URL types.
- **Run:** the merged plist is written into the guest bundle, so `Bundle.main.infoDictionary` sees it. iOS still reads TCC, background modes and URL schemes from Appwright inside the container. The docs say so; the UI makes no in-app promise for those keys.
- **Errors:** a malformed plist, a non-dictionary root, or a protected key with a wrong-typed value fails the build. The error names the file and line, reaching the agent like a compile error.
- The merge is a pure function in EditRunKit with unit tests, used by both `GuestPackager` (Run) and `ExportPlist` (Export).

## Entitlements (Export only)

- Apps running inside Appwright always have Appwright's entitlements. `App.entitlements` is ignored on Run, with an info note in the Run log the first time.
- **Export** ad-hoc signs the main executable with `App.entitlements` embedded in its code signature, which is where signers read entitlements. Use the existing on-device signing path if it can embed entitlements; the planner confirms which (`Runtime/SignPolicy.swift`, LiveContainer's signer).
- **Denylist:** keys that would make the IPA unusable or that no signer grants are dropped with a warning. At minimum: `get-task-allow` is left to the signer, plus `platform-application` and `com.apple.private.*`.
- **Export sheet note:** list the entitlements and mark which ones SideStore/AltStore will likely keep (App Groups, Inter-App Audio, Game Center) and which they will likely drop (iCloud, push, HealthKit, Sign in with Apple, others).
- **Plan step 1 is a device gate.** Export a test app with App Groups plus one dropped key, then install with SideStore and one other signer (Feather or ksign). If neither honors the embedded entitlements, stop. Ship Info.plist and the icon without entitlements, and record the finding on #7 and in docs/roadmap.md.

## App icon

- **Edit icon sheet:** gains **Choose Image** (Photos or Files) and **Remove**. The chosen image is normalized and written to `AppIcon.png`:
  - square required, otherwise centre-cropped with a preview;
  - stored at 1024 px, upscaling smaller images with a warning below 1024;
  - transparency flattened onto white.
- **Uses:** export (the four PNG sizes replace `AppIconRenderer` output), the project list, the Apps tab and Add to Home Screen. The symbol and tint remain the fallback and stay editable.
- **Bad image data:** an unreadable or non-square `AppIcon.png` (e.g. written by hand or by import) falls back to the symbol tile, with a warning in the build log.

## Info & Entitlements screen

A small screen in the project settings sheet, next to Build Settings. It reads and writes the two files, so they stay the source of truth, and has a link to open each one in the editor.
- **Usage strings:** add a string from a list of common `NS*UsageDescription` keys, edit or remove it.
- **Supported orientations** (iPhone and iPad) and the **marketing version**.
- **Entitlements:** App Groups (identifiers) and Game Center, each showing the signer note.

Hand-written keys the screen doesn't model are preserved untouched. Raw-file parse errors show as a banner with "Open in editor".

## Xcode import

These files are no longer skipped (`ImportSkipCounter`):
- **The app target's Info.plist** becomes `Info.plist`, without protected keys and without values containing `$(…)` build-setting references.
- **The app target's entitlements** (its `CODE_SIGN_ENTITLEMENTS`, from the same target as its `INFOPLIST_FILE`) become `App.entitlements`. Without one, the first `*.entitlements` in path order outside extension, watch and test folders. Values with `$(…)` are dropped.
- **The largest image in `AppIcon.appiconset`** becomes `AppIcon.png`, normalized as above.

The import report lists what was brought in and what was dropped, and why.

## Agent

- The system prompt and project context mention the three files, the protected keys, and that permission keys and entitlements only take effect in exported apps.
- The agent edits them with its existing file tools. **No new tool** (strict-tool cap: see `AgentTools.strictToolNames`).
- Build errors from the plist reach the agent the same way compile errors do.

## Out of scope

Asset catalogs (`.xcassets` compile), alternate icons, app extensions, per-configuration plists, and a Release rebuild.

## Testing

- **Unit:** the merge (protected keys, overrides, usage-string fallback, errors with line numbers), the entitlements denylist, icon normalization (crop, scale, alpha), import mapping, and preserving unmodeled keys in the screen's read/write.
- **E2E (sim):** a project with `Info.plist` + `AppIcon.png`. Run shows the custom display name. Export's IPA plist has the merged keys and the custom icons; the list tile shows the image.
- **Device:** the step-1 entitlements gate, then Evan's batch retest (export plus SideStore install, and icon on the home screen).
