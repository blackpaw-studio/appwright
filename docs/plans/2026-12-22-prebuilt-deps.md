# Plan: prebuilt contributor dependencies (#17)

Spec: `docs/specs/2026-12-22-prebuilt-deps.md` (wins on conflict).

## What I checked
- **Leaks:** each slice of the current `libToolchainKit.a` has exactly two `/Users/...` strings, from `swift/lib/Demangling/Demangler.cpp` and `swift/lib/SILOptimizer/Mandatory/SendNonSendable.cpp`. There are no `/private`, `/Applications` or `/opt/homebrew` paths. The clang headers are clean.
- **Host build is reusable:** it only supplies tablegens and native tools, so only the `ios` and `iossim` variants need rebuilding.
- **Don't rebuild in the main checkout:** it is on `spec/issue-7-info-entitlements-icon`, and its `work/dist` feeds real builds.
- **Prefix map:** `-ffile-prefix-map` also covers debug and macro paths. In a small probe, CMake kept a symlinked source path as written and the map rewrote it.
- **Archives:** `libtool -static -D` gave identical archives after an mtime change.
- **zstd:** macOS `tar` lists no zstd support, so `zstd` becomes a contributor prerequisite.
- **Source checkout:** all six repos match the commits in `docs/building.md`. `swift` and `llvm-project` each have one modified file, as the patches expect.

## Order
- **Track A (steps 1–6):** start now; no rebuild needed.
- **Track B (steps 7–11):** starts after the step 6 review. Editing a key input after step 7 means re-stamping or rebuilding.

---

## Track A

### 1. Content key
**Files:** new `scripts/deps-lib.sh` (sourced), `scripts/deps-key.sh`, `scripts/tests/test_deps_key.sh` (plain bash, styled like `test_tag_versions.sh`).

**Interfaces**
- `deps-lib.sh` holds the pins `DEPS_XCODE_BUILD=27B52` and `DEPS_MIN_IOS=17.0`, plus `deps_key <root>` and `xcode_build`.
- `deps-key.sh` prints the 64-hex key; `--inputs` prints the hashed lines for debugging.
- Inputs, one sorted (`LC_ALL=C`) line each:
  - the six repo/commit pairs parsed from the `docs/building.md` table (error unless exactly six)
  - path + sha256 of `patches/*`, `host/Toolchain/*`, `build-host.sh`, `build-ios.sh`, `package-toolchain.sh`
  - the two pins
- Use the **pinned** Xcode build, never the detected one, so every machine gets the same key. Skip dotfiles.

**Failing tests first** (on a temp copy of the inputs)
- Same key on two runs, from another cwd, under another `LANG`, and after `touch`.
- Key changes when a patch, `ToolchainShim.cpp`, `build-ios.sh`, a table commit or a pin changes.
- Key does not change for a prose edit in `building.md` or an added `.DS_Store`.
- A missing table row is an error.

**Verify:** `bash scripts/tests/test_deps_key.sh && shellcheck scripts/deps-*.sh`

### 2. Path-stripped, stamped build scripts
**Files:** `scripts/build-ios.sh`, `scripts/package-toolchain.sh`, `scripts/deps-lib.sh`; new `scripts/check-no-build-paths.sh`, `scripts/tests/test_deps_build_stamp.sh`.

**Changes**
- `build-ios.sh`:
  - Add `-ffile-prefix-map=<path>=/appwright` to the C and C++ flags, for both `$ROOT` and the real path behind `work/src` and `work/build/host`.
  - Take `MIN_OS` from the pin.
  - Delete `work/build/<variant>/.deps-key` at start. Write it only after a complete `all all` run, using the key computed at start.
- `deps-lib.sh`: `check_toolchain_sources <src>` requires HEADs to match the table, both patches applied, and no other modified files. It runs before stamping.
- `package-toolchain.sh`:
  - Same prefix maps on the shim compile, and `libtool -static -D`.
  - Write `work/dist/ToolchainKit.build-key` only if every packaged variant's stamp equals the current key; otherwise warn and remove it. Local toolchain hacking must keep working.
- `check-no-build-paths.sh <file|dir>...`: fail and list matches for `/Users/`, `/private/tmp/`, `$HOME` and the build root. Checking `/Users/` alone would pass vacuously for a build made under `/private/tmp`.

**Failing tests first**
- The leak check fails on a tiny object with `__FILE__` under a forbidden root and passes when it is prefix-mapped.
- The source check rejects a wrong HEAD, a missing patch and an extra dirty file (small temp git repos).
- Packaging with a stale variant stamp leaves no `ToolchainKit.build-key`.
- The CMake flags themselves are config; step 7's leak check covers them.

**Verify:** the new test, plus `check-no-build-paths.sh ~/.leo/agents/ondevice-swift/work/dist/ToolchainKit.xcframework`, which must **fail** with the two known files per slice.

### 3. `fetch-deps.sh`
**Files:** new `scripts/fetch-deps.sh`, `scripts/tests/test_fetch_deps.sh`.

**Manifest** `scripts/deps.json` (generated in step 8; tests use a fixture):
```json
{"key":"<64 hex>","tag":"deps-<key12>","xcodeBuild":"27B52",
 "assets":[{"name":"toolchainkit-ios-<key12>.tar.zst","kind":"ios","url":"…","sha256":"…","size":0}]}
```
Kinds are `ios`, `iossim` and `clang-headers`.

**Flow** (`[--sim|--device|--all] [--any-xcode] [--force]`, default `--all`)
1. Check tools (`curl`, `zstd`, `python3`, `xcodegen`), naming the `brew install` line for anything missing.
2. Check the Xcode build. A mismatch fails with found and wanted; `--any-xcode` downgrades it to a warning.
3. Compare `deps-key.sh` with `deps.json`. A mismatch or missing manifest means "prebuilt set is stale", with a pointer to `docs/building.md`. Nothing is downloaded.
4. If `ToolchainKit.xcframework` exists without a fetch stamp, it was built locally: refuse unless `--force`.
5. Download to `work/dist/deps-cache/<key12>/*.part`, check size and sha256, then rename. On mismatch, delete the `.part`, print got/want, and leave `work/dist` untouched.
6. Unpack to a staging dir on the same volume. Run `xcodebuild -create-xcframework` over the requested slices plus any already fetched for this key, then swap it in. Headers go to `work/dist/clang-headers/lib/clang/21/include`. Remove `ToolchainKit.build-key` and write `work/dist/deps.stamp` last.
7. Run the local Apple-derived steps:
   - always: `LLVM_BUILD=work/dist/clang-headers make-resource-dir.sh`, `fetch-lc-deps.sh`
   - device: `retag-plugins.sh ios`
   - sim: `retag-plugins.sh sim`, `spike/stage-testing.sh sim`, then `build-slice.sh` (it needs the resource dir)
8. Print the next commands for the chosen mode.

Local steps get their own stamp: Xcode build plus a hash of those scripts, `samples/` and `MacroOSCompat.c`. Otherwise a later change to `retag-plugins.sh` would be skipped, because it isn't in the toolchain key. A re-run is a no-op only if the stamps match **and** the outputs exist.

**Failing tests first** (temp root with the real `fetch-deps.sh`, `deps-*.sh` and key inputs; logging stubs for the local-step scripts; an `xcodebuild` stub on `PATH`; tiny `file://` assets)

| Case | Expect |
| --- | --- |
| Good fetch `--all` | xcframework, headers and stamp exist; local steps ran in order |
| Rerun | exit 0, no download, no local step (delete the fixture assets first to prove it) |
| sha mismatch | non-zero, got/want shown, existing `work/dist` unchanged, no `.part` |
| Stale key | non-zero, mentions `docs/building.md`, nothing downloaded |
| Wrong Xcode | non-zero with both builds; `--any-xcode` warns and continues |
| `--sim` then `--device` | both slices present |
| Locally built toolchain present | refuses; `--force` replaces it |
| Local step fails | non-zero; the next run retries it without downloading again |
| Output dir deleted | the next run restores it |

**Verify:** `bash scripts/tests/test_fetch_deps.sh && shellcheck scripts/fetch-deps.sh`

### 4. `publish-deps.sh`
**Files:** new `scripts/publish-deps.sh`, `scripts/tests/test_publish_deps.sh`.

**Prepare (default, no network)**
- Refuse unless Xcode is the pinned build, `ToolchainKit.build-key` equals the current key, both slices exist, and the leak check passes.
- Stage each archive with a sorted file list, fixed mtimes, uid/gid 0 and no xattrs or mac metadata, then `zstd -19`.
- Put these in every archive: `LICENSES/`, the relevant NOTICE text, `SOURCES.txt` (commits + key) and `patches/`.
- Refuse to pack `libclang_rt*`, `*.dylib`, `*.tbd`, `*.swiftinterface` or `Testing.framework`.
- Write the archives to `work/dist/deps-assets/<key12>/`, write `scripts/deps.json`, and print the exact `gh` command.

**`--publish` (maintainer only)**
- Also require: `deps.json` committed, clean tree, HEAD on origin, asset hashes equal to `deps.json`, and no existing release or tag.
- Run `gh release create deps-<key12> <assets> --repo blackpaw-studio/appwright --target <HEAD sha> --prerelease --latest=false --title … --notes …`.
- Re-download each URL without credentials and verify its sha256.

**Failing tests first** (`gh` stub that logs its arguments): refuses on a stale build key, a leaked path or a forbidden file; two prepares give identical hashes; prepare never calls `gh`; `--publish` passes `--prerelease --latest=false` and refuses when the release exists.

**Verify:** `bash scripts/tests/test_publish_deps.sh && shellcheck scripts/publish-deps.sh`

### 5. Docs and licenses
- **New `CONTRIBUTING.md`:** prerequisites (Xcode 27B52, `brew install zstd xcodegen`), fetch, simulator build, `swift test`, unsigned IPA, how to send a PR, and what to do when the set is stale. No email address; contact is GitHub issues.
- **`docs/building.md`:** short "use prebuilts unless you're changing the toolchain" lead, plus a maintainer section on refreshing the set. Keep the commit table format, since the key parses it.
- **`README.md:111-117`:** point to `CONTRIBUTING.md` first.
- **`NOTICE`:** add `swift-experimental-string-processing` (Apache-2.0, compiled into the compiler). Check `llvm/lib/Support` for bundled third-party notices and include any found.

### 6. Review gate
Fresh-context review of steps 1–5. Bar: P0/P1 and anything a contributor can realistically hit. Focus on overwriting a local toolchain, verify-before-unpack, key determinism, and what can get into an asset. Then freeze the key inputs.

---

## Track B

### 7. (a) ONE-TIME PATH-STRIPPED REBUILD: heavy, background
**Preflight:** `df -h /System/Volumes/Data` must leave ≥50 GB free afterwards. It showed 141 GB free, and I estimate about 5 GB of new output. Load was 68, so queue through `heavy`.

**Where:** a durable worktree of this branch (this one is under `/private/tmp` and may be cleared). Symlink `work/src` and `work/build/host` to the main checkout; build outputs stay in the worktree.

1. `heavy scripts/build-ios.sh ios llvm`, then `ios cmark`, then `ios swift configure`.
2. Fail-fast check: `ninja -C work/build/ios/swift` on `lib/Demangling/CMakeFiles/swiftDemangling.dir/Demangler.cpp.o` and `lib/SILOptimizer/CMakeFiles/swiftSILOptimizer.dir/Mandatory/SendNonSendable.cpp.o`, then run the leak check on both. Stop here if either leaks.
3. `heavy scripts/build-ios.sh ios` (finishes and stamps), then `heavy scripts/build-ios.sh iossim`.
4. `scripts/package-toolchain.sh ios iossim`.

Earlier contended runs took 53–56 min (LLVM) and 23–53 min (Swift) per variant, so use background jobs only.

**Verify:** `cat work/dist/ToolchainKit.build-key` equals `scripts/deps-key.sh`; `scripts/check-no-build-paths.sh work/dist/ToolchainKit.xcframework` passes; `lipo -info` shows arm64 for both slices.

### 8. Prepare and rehearse before anything is public
1. Run `scripts/publish-deps.sh`; commit `scripts/deps.json`; push the branch.
2. In a scratch clone, point `deps.json` at the local assets with `file://` URLs, then run `fetch-deps.sh --all` and a simulator build.
3. Boot a simulator, then build and run one sample project in the app. This proves the rebuilt compiler works, not just links. Shut that simulator down afterwards.

### 9. (b) MAINTAINER-ONLY PUBLISH
**Implementers never run this.** The orchestrator shows Evan the exact `gh release create` command, asset list and sizes, gets approval, then runs `scripts/publish-deps.sh --publish` in that same session.

**Verify:** `gh release view deps-<key12>` shows a pre-release, and `gh release list` still marks the app release as Latest.

### 10. (c) CLEAN-CLONE ACCEPTANCE
Fresh directory, public URLs, no `work/src`. Check disk first.
```sh
git clone --branch spec/issue-17-prebuilt-deps https://github.com/blackpaw-studio/appwright.git && cd appwright
time scripts/fetch-deps.sh --all
time scripts/fetch-deps.sh --all                  # must be a no-op
(cd host && xcodegen generate && heavy xcodebuild -project OnDeviceSwift.xcodeproj -scheme OnDeviceSwift \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ../work/build/dd build)
(cd host/EditRunKit && heavy swift test)
scripts/build-device-ipa.sh 1.0.0 --dev           # queues itself; don't wrap it in heavy
test ! -e work/src && du -sh work
```
- Report time and disk per stage.
- Run `check-no-build-paths.sh` on the unpacked published assets.
- Run all four new shell tests plus the existing `scripts/tests/`.
- Delete the clone and its DerivedData afterwards. The IPA is a test artifact; don't publish it.

### 11. Close out
Review the changes since step 6, open the PR with the acceptance numbers, and merge after approval. Update the "not confirmed" list in `docs/building.md` with what step 10 proved. The #17 reply needs separate approval.

---

## Risks
- **Key churn:** even a comment edit in `build-ios.sh` or the shim makes the set stale, so each such PR needs a maintainer publish. If only comments changed, rerunning `build-ios.sh <variant>` should re-stamp without recompiling.
- **Publish precedes merge:** the release tag points at a branch commit, which a squash merge leaves off `main`. The tag keeps it reachable.
- **Not bit-reproducible:** archives are deterministic for the same library, but I haven't shown that two compiles match. The key identifies the inputs; the sha256 identifies the asset.
- **Swift-side paths:** none leak today, so the plan adds no Swift flag. If step 7 finds one, add `-file-prefix-map` to the Swift flags.
- **`--any-xcode`:** `retag-plugins.sh` and `dryrun.sh` assume SDK 27.2 and clang 21, so other Xcodes may fail later. The warning should say so.
- **`swift test` from a fresh clone** has never been confirmed; a failure there may be pre-existing.

## Open questions (none block Track A)
1. **Testing frameworks:** the spec says `fetch-deps.sh` produces them, but its step list omits them. I included `stage-testing.sh sim`; the simulator build works without it, but guest tests need it.
2. **Main checkout:** should it move to the rebuilt toolchain after merge? I'd do that at the next release build, with a device check, not in this PR.
