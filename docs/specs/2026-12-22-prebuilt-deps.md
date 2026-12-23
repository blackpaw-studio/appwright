# Prebuilt dependencies for contributors (#17)

Status: draft, 2026-12-22. Issue: blackpaw-studio/appwright#17.

## Goal
A contributor with the pinned Xcode can go from a fresh clone to a simulator build, the unit tests, and an unsigned device IPA without building the Swift/LLVM toolchain. Today that takes an ~11 GB source checkout and hours of compile.

## What gets published
Only artifacts we may redistribute:
- `ToolchainKit.xcframework` (ios + iossim slices) with `ToolchainKit-headers`, zstd-compressed, one asset per slice. Each slice is about 85 MB compressed.
- Clang builtin headers (`lib/clang/<v>/include`) from the pinned llvm-project commit.
- License/NOTICE files for every bundled component (Apache-2.0 with LLVM exception, cmark BSD/MIT, …).

Never published, because they come from Apple: `libclang_rt.*`, macro plugins, SDK slices, Testing frameworks. `fetch-deps.sh` produces these locally from the contributor's Xcode using the existing scripts. OpenSSL keeps its existing pinned upstream fetch (`fetch-lc-deps.sh`).

## Versioning
- A content key is the sha256 over the toolchain inputs: source commits from docs/building.md, `patches/*`, the build and package scripts, `host/Toolchain/*`, the Xcode build version and the min iOS version. It's printed by `scripts/deps-key.sh`.
- Assets go on a GitHub release tagged `deps-<key12>`. It's marked as a pre-release and not "latest", so it never shows as an app release. Old `deps-*` releases stay up for old commits.
- The committed manifest `scripts/deps.json` holds the key, the release tag, and each asset's URL, sha256 and size. It's updated in the same PR as any change to the inputs.

## Publishing (maintainer)
- `scripts/publish-deps.sh` refuses unless the local build matches the current key.
- Build paths must not leak the maintainer's home directory. The build uses `-ffile-prefix-map`/`-fdebug-prefix-map` and reproducible archive flags, and publishing fails if `strings` finds `/Users/` in the binaries.
- It runs `gh release create`. I run it with Evan's approval and the exact command shown.
- The current Dec 2 build is rebuilt once under the new flags before the first publish, after a disk check.

## Fetching (contributor)
`scripts/fetch-deps.sh [--sim|--device|--all]`:
1. Check Xcode is the pinned build; warn and continue only with `--any-xcode`.
2. Download from `deps.json`, verify sha256, unpack into `work/dist/`, and record the key in a stamp file. Re-runs are no-ops while the key is unchanged.
3. Run the local Apple-derived steps: `retag-plugins.sh`, `make-resource-dir.sh` (pointed at the fetched headers), `fetch-lc-deps.sh`, and `build-slice.sh` for `--sim`.
4. Print the next command (`xcodegen` + build).

If the inputs changed but `deps.json` wasn't refreshed, it says the prebuilt set is stale and points to the build-from-source guide.

## Docs
- `CONTRIBUTING.md`: fetch, build, test, and how to send a PR.
- `docs/building.md` keeps the from-source path for toolchain work.
- Reply on #17 once it's live (text approved separately).

## Acceptance
- A clean clone in a new directory runs `fetch-deps.sh --all`, then a simulator build, then `swift test` in EditRunKit, then `build-device-ipa.sh` without signing. All pass with no `work/src`, and the time and disk used are reported.
- The sha mismatch, stale key and wrong Xcode cases each fail with a clear message (shell tests, no network: a local file:// fixture).
- A grep of the published assets finds no `/Users/` paths.

## Out of scope
- A public CI workflow building the app.
- Redistributing any Apple-derived binary.
- Whether the shipped IPA may bundle Apple macro plugins and `libclang_rt` (pre-existing, raised separately).
