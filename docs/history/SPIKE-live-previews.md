# Spike: live previews (`#Preview` in a pane)

Created 2026-12-15. Status: Phase 0 feasibility spike, done. Spec: `docs/specs/2026-12-15-live-previews.md`. Plan: `docs/plans/2026-12-15-live-previews.md`. Branch: `spike/live-previews`.

## Question

Can Appwright build a file's `#Preview` with the on-device toolchain, run it live in a pane or sheet beside the editor, and relaunch it after each edit, without private preview API, leaks or host crashes, and fast enough to feel live?

## Approach

1. **Scan and rewrite.** `PreviewScanner` finds the `#Preview` blocks by reading the source. `PreviewRewriter` turns each one, in the build's snapshot only, into a callable root. Line numbers don't move. Columns move on the lines where a preview opens, closes or turns into a view's `body` (so on all of a one-line preview), and `PreviewRewrite` maps the compiler's diagnostics back to the user's columns.
2. **Build mode.** `BuildMode.preview(file:index:)` adds a generated UIKit main (`GuestPreviewMain`) that hosts the chosen root. The app's own entry is renamed and never runs. Previews install in their own slot (`….appwright-preview`) and never touch LastBuild.
3. **Hosting.** `GuestLauncher` takes a presentation target (`cover` or `inline`). `-embedded-runtime` (DEBUG, simulator) runs guests in the real LiveContainer/LiveProcess runtime instead of the stub.
4. **Scenarios.** `scripts/sim-preview-e2e.sh` drives the real in-app pipeline on the simulator: default (builds), `--inline`, `--relaunch`, `--stress`, `--timing`, with `--embedded` for the real runtime. `scripts/spike/preview-crash-sweep.sh` lists every host crash in N half-typed builds instead of stopping at the first.

The sample is `samples/previews/`: 7 previews covering a private view, `@available`, `@Previewable`, a UIView, a UIViewController, a text field and a layout probe.

## Measure

- Every sample preview builds, installs, prints its marker and renders.
- The size, safe area, touches, typing and appearance the guest itself reports, against its container.
- 20 edit → build → relaunch cycles: live guests, controllers, footprint, blank gap.
- Half-typed builds in one process: host crashes, footprint, whether a good build still works.
- Edit → visible preview, the median of 5 edits after a warm-up.

## Kill criteria (from the plan)

- The in-app compiler rejects the rewrite, or the view doesn't render.
- Real hosting works but can't be laid out, touched or typed into.
- A leak or stale scene that can't be fixed, or repeatable host crashes on ordinary half-typed code.
- Over 3 s from edit to preview on the simulator (device bar: 6 s).

## Results

| # | Question | Result | Evidence |
|---|---|---|---|
| 1 | Build and render a `#Preview` | **Pass** | All 7 build with the in-app compiler, print their markers and render (screenshots viewed). `@Previewable @State` updates live. LastBuild and the user's files don't change. |
| 2 | Host it inline | **Pass (simulator, real runtime)** | The guest's reported size matches its container in a pane, a resized pane and both sheet sizes. Taps, typing and light/dark reach it. A normal Run still gets the full-screen cover. Rotation not tested. |
| 3a | Relaunch loop | **Pass after a fix** | 20 cycles: at most 1 live guest, footprint flat at 49 MB, the old preview stays up until the build succeeds. Replaced guests' controllers leaked (7 of 20) until `GuestLauncher` released them. |
| 3b | Half-typed code | **Pass after two fixes** | Two kinds of half-typed code crashed the host every time. Both are now caught before the compiler and reported as compile errors at the code that caused them. With both checks: **0 crashes in 900 builds** (616 reached the compiler, 284 were stopped before it), and 0 in 900 of source the checks weren't written against (887 reached it, 13 stopped). |
| 4 | Latency | **Pass** | **2.40 s** median from build start to visible preview (2.38–2.44 s). About 3.9 s from the last keystroke, with the 1.5 s debounce. |

### Latency by phase (median of 5, real runtime, simulator)

| Phase | ms |
|---|---|
| Frontend | 331 |
| Link | 165 |
| Package, install, sign | 9 |
| Launch to first scene | 245 |
| First scene to visible content | 1,637 |
| Outside the phases | 19 |
| **Total** | **2,403** |

Other numbers:
- **Cold first build:** 33–38 s (empty module cache).
- **Blank gap on relaunch:** 1.87 s median and 2.43 s max, measured in the pixels of a screen recording. The pane is black for all of it. The guest's own report agrees (1.88 s).
- **The gap is process start, not hosting.** The same guest installed as a standalone app took 1.94–1.99 s from `simctl launch` to its content. A sample of that start was mostly dyld loading frameworks. The simulator's dyld may not be representative of a device.

### Half-typed code: what crashed

| Source | Where | Why |
|---|---|---|
| `@State var name`, no type or value yet | `StateMacro.expansion` in Apple's SwiftUI macro plugin (SIGTRAP) | The plugin asserts. Xcode runs plugins in their own process; we run them in ours. |
| `#Preview` with an unclosed bracket | `MissingConformanceFailure::diagnoseTypeCannotConform` in the compiler (SIGSEGV) | A bad pointer while it writes the error. Apple's compiler reported errors on the unclosed previews we tried, so this looks specific to our open-source build. |

- `MacroTraps` finds both in the user's files before the snapshot is rewritten, and the build ends as `compileFailed` with the error's file, line and column. Neither form compiles in normal code. Accepted false positives: the scan ignores `#if`, so a trapped form inside an inactive branch is refused, and so is a project-defined non-generic `State` property wrapper.
- As first built, this was wrong for the preview being shown. If that one (or one before it) wasn't closed, the scanner dropped it and the build ended with "Snapshot failed: The preview isn't in X any more." and no diagnostic. The review found it: every stress source kept the built preview whole. 21 cases now cut the built preview or the first one; all report the right line.
- Sweeps before the second check: 6 crashes in 600 builds, then 2 in 900 (a different mix of cuts), all the `#Preview` one. How many of those builds reached the compiler wasn't recorded.
- The results of the 900-build sweeps weren't kept: each sweep replaces the last one's files. The counts above are from their console output. The last stress run is on disk (`work/dist/sim-guests/previews/stress.json`, gitignored): 160 builds, 100 reached the compiler, 60 stopped before it, no crash.
- The sweeps cut files off at a point, cut them off and close the brackets, cut one line short, and try 18 balanced but unfinished preview bodies, in the previewed file and in another file.

## Surprises

1. **The first 100-build stress run would have under-reported.** It stopped at the first crash, and after the first fix it passed. The second crash only showed up with a wider source and different cut points.
2. **A normal Run has both crashes today.** The same two sources kill the host in `.app` mode. The bug predates this branch and is in the shipped app. The checks here cover preview builds only.
3. **"First scene" isn't "visible".** The runtime reports it about 1.6 s before anything is drawn. A spinner tied to that event would vanish onto a black pane.
4. **`#Preview` in other files stays a macro.** Only the previewed file is rewritten, so a broken preview elsewhere still fails the build.
5. **Some previews fail with an error in the generated main.** One inside `#if DEBUG` gives "cannot find '__AppwrightPreview_0' in scope", because guest builds don't define `DEBUG` (Phase 1 preview builds will). One whose `@available` is newer than the deployment target gives "'__AppwrightPreview_0' is only available in iOS …". An `@available` the target meets works. Checked with Apple's compiler.
6. **A non-view body can still get a poor message.** Most now say "This preview doesn't return a view." or name the type. `#Preview { 1 }` and `#Preview { return }` get the compiler's own "failed to produce diagnostic for expression; please submit a bug report".
7. **idb can't load Xcode 27's SimulatorKit.** The script starts its own companion against an older Xcode.

## Decisions

- **Rewrite into one enum per preview** (`__AppwrightPreview_<n>`), not a global function, so an `@available` before the preview still covers one declaration.
- **`@Previewable` becomes members of a nested `View` struct.** Statements before the last `@Previewable` become members too, so `let _ = …` or a view expression there won't compile.
- **Widget previews (`as:`) are skipped.**

## GO / NO-GO

**Provisional GO.** Everything that can be shown on the simulator passes. Nothing has run on a device, and the device bar (≤ 6 s) is open.

**3b is the weakest pass.** As first built, it met the plan's hard NO. It passes because both crashes have a small, exact cause that can be caught in the source. That is a list of known crashes, not isolation: an unknown third one would still take the app down, and previews compile half-typed code far more often than Run does.

Recommended for Phase 1:
- Apply `MacroTraps` to app and tests builds too.
- Save the editor's text before every preview build, so a crash costs a relaunch and not work. After a crash, start with previews paused.
- Keep a snapshot of the old preview on screen until the new one has drawn, to hide the black gap.
- Run the crash sweep at the integration gate.
- Teach the preview slot to `GuestInstaller+Ownership`, `SignPolicy`, uninstall and the orphan sweep. Don't stamp last launch or `runningProjectID` for previews.

Open device risks (in the retest list): signing and launch time under LiveProcess, rotation, the hardware keyboard, memory with the host and a guest both live, and whether the two crashes and their checks behave the same there.

Decided by Evan at GO (2026-12-15), listed in the spec: preview builds define `DEBUG`, and the preview pauses while the agent works.
