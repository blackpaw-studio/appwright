# Export IPA: staleness guard

## Problem
Export IPA packages the snapshot taken at the last install. After edits (by the user or the agent) without a rebuild, the exported IPA silently ships an older build.

## Behaviour
- The Export IPA sheet always shows which build it will export: "Build N · <relative date>".
- If the project's build inputs changed since that build, the sheet says so ("You've made changes since this build") and makes **Rebuild & Export** the primary action. Exporting the existing build stays available as a secondary action. It is never blocked.
- Rebuild & Export builds and installs without launching (`ProjectBuildModel.build(launch: false)`), shows progress in the sheet, then exports the fresh snapshot. If the build fails, the sheet shows the failure and still offers exporting the old build.
- No metadata (a snapshot from an older version): show "Build N" with no date, state unknown, and offer Rebuild & Export as secondary. Never claim the build is up to date.

## Detection
- New `InputsDigest`: SHA-256 over sources (in `fileOrder`), asset names and bytes, `project.build` settings, the bundle ID, and package inputs. Toolchain stamps are left out, so a host app update doesn't mark every export stale.
- Recorded at install, alongside the pristine snapshot, in a sidecar `Pristine/<bundleId>.json`: the digest, build number and date. Written atomically with the snapshot.
- Recomputed when the sheet opens, from the project store, without building, and compared with the sidecar.

## Accepted
- False positives: comment or whitespace edits, file reordering.
- False negatives: a toolchain or host update. The old build is still a valid app.

## Out of scope
- Background builds; automatic rebuild without asking.
