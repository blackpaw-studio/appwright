# Clear Cache (PR #27)

Settings gets a one-tap way to free the space Appwright's caches use. Builds on ruri1208's PR #27.

## What it clears
In `Library/Caches` only, matched by name: `Build`, `ModuleCache-*`, `Packages`, `PackageBuilds-*`, `WebPages`, `AppleDocs`.
Everything else stays: `tmp`, `Exports`, `ModelLists`, any name not listed, projects, chats, runs and the iOS SDK.
A listed name that is a symlink is not followed: neither sizing nor clearing touches its target.

## Behavior
- A "Clear Cache" row built from `SettingsRow`, in the same section as Signing & Runtime, showing the current size of the
  folders above. The size is worked out off the main thread and refreshed when Settings appears and after clearing.
- The row is off while a build runs, and when there is nothing to clear.
- Tapping asks first. The confirmation says the next build will be slower and packages will download again, and that
  projects are not affected.
- Clearing holds `ToolchainLock`, off the main thread, so no build starts halfway through. If a build took the lock between
  the tap and the confirmation, nothing is deleted and the person is told a build is running.
- A spinner shows while clearing; a second clear can't start.
- Afterwards it says how much was freed, counting only what was actually removed. If something couldn't be removed it says
  so, along with what was freed.
- A build started after clearing, in the same app process, works.

## Structure
- Folder choice, sizing and removal live in `host/EditRunKit`, with the caches folder and file operations passed in, and are
  tested there. So is the state the row shows, with the lock injected through the existing `ToolchainGate`.
- `host/Sources` holds only the view and live wiring.
- New text goes through the String Catalogs like the rest of the app.

## Removed from the PR
`.github/workflows/build.yml`, and the `VStack` and reindentation in `SettingsRootView`.
