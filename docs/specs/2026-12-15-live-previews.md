# Live previews: render `#Preview` blocks live in the editor

Status: draft, 2026-12-15. Spike first. The feature is built only on a spike GO.

## Why

The only way to see UI today is a full Build & Run, which takes over the screen. Xcode users expect `#Preview`: a live, interactive render next to the code that updates as they type. The pieces already exist: `libPreviewsMacros` ships and expands on device, guest tests proved the generated-main build mode (`BuildMode.tests`), and `GuestContainer` already embeds the guest scene as a child view controller.

## Decisions (Evan, 2026-12-15)

- **Live, interactive from the start.** The preview is a real running scene in an editor pane, not a snapshot.
- **The preview replaces the running app.** One guest at a time. Opening the preview stops the running app, and closing the preview doesn't relaunch it.
- **Auto-refresh after typing, with a pause toggle.** About 1.5 s after the last keystroke the preview rebuilds and relaunches, so its state resets. There is no hot reload. A pause toggle in the pane stops auto-refresh so you can keep interacting with the current preview.

## Decisions at GO (Evan, 2026-12-15)

- **Preview builds define `DEBUG`**, so previews inside `#if DEBUG` work.
- **The preview pauses while the agent works.** It refreshes once, at the end of the agent's turn.
- **No black gap on relaunch.** A snapshot of the old preview stays up until the new one has drawn.
- **After a host crash,** the editor text is saved and previews start paused.

## Phase 0: feasibility spike (GO/NO-GO)

The spike answers these in order and stops at the first hard NO. Results go in `docs/history/SPIKE-live-previews.md`.

1. **Reach the preview content.** Can a generated `main` get the view out of one chosen `#Preview` block without private API? The candidates, in order of preference:
   - (a) A source rewrite at build time that turns each `#Preview` closure in the snapshot into an internal `@MainActor` function the generated main can call. The rewrite gets index and name from the source scan below.
   - (b) Calling the macro-generated `PreviewRegistry.makePreview()` and unwrapping `DeveloperToolsSupport.Preview`.
   Record which works. If `@Previewable` bodies break (known plugin/compiler mismatch), note it; that is not a NO.
2. **Inline scene.** Can the LiveProcess guest scene be hosted in a non-full-screen container (a pane on iPad, a sheet on iPhone)? Check that touch works, the guest lays out to the container's size, it resizes when the container does, safe area is sane, and the keyboard works in a `TextField`.
3. **Relaunch loop.** Can the preview stop and relaunch on each edit without leaking, crashing the host, or leaving a stale scene?
4. **Latency.** Warm edit→live preview on device. Build while the old preview stays up; only kill and launch after the build succeeds.

Steps 1, 3 and 4 are proven on the simulator first. Step 2 is proven in the simulator and gets a device check in `work/dist/s15-retest.md`, per batch device testing.

- **GO:** 1–3 pass and warm edit→preview takes ≤ 6 s on device (≤ 3 s on simulator).
- **NO-GO:** a written report of where it broke. If step 2 is the only NO, the named alternative is a static snapshot (the guest draws the view to PNG via the P-10 `GuestShot` path). That needs Evan's call; don't build it unasked.

## Phase 1: feature (only after GO)

**Build mode.** `BuildMode.preview(file:index:)` sits next to `.tests`:
- It generates the guest `main`, renames the app entry point the same way `.tests` does, and hosts the chosen preview's view in a `UIHostingController` as the root of the scene.
- It installs in its own slot (`<appId>.appwright-preview`), reuses cached package builds, and never writes the app's `LastBuild`.

**Finding previews.** A source scan of the current file finds the `#Preview` blocks, with an optional name string and source order. It uses no `PreviewRegistry` internals at run time. The scan is pure logic and unit-tested: named and unnamed previews, several per file, `#Preview` inside comments and strings (ignored), and traits arguments (accepted and ignored).

**UI.**
- **iPad (regular width):** a trailing preview pane beside the editor, toggled from the toolbar.
- **iPhone (compact width):** the same toolbar toggle opens a sheet with `.medium`/`.large` detents and background interaction enabled, modelled on the agent sheet.
- **Pane header:** the pause toggle (see Pause below), and a menu that picks the preview by name, or "Preview 1, 2…" if unnamed. The first preview is the default, and the choice is remembered per file for the session.
- **States:** building (spinner over the stale preview), live, build failed (an error summary, with a tap to list the errors in the pane, on iPad as on iPhone; tapping one shows its line in the editor; the last good preview stays visible underneath), crashed (the existing crash summary plus a Retry button), and "No previews in this file".

**Refresh.** An edit to any project file starts a 1.5 s debounce, then a preview build. A newer edit supersedes an in-flight preview build. The compiler can't be interrupted, so the superseded build finishes, is discarded unlaunched, and the newest edit builds next. Switching files picks that file's first preview and rebuilds. A Build & Run while the preview is open closes the preview.

**Pause.** The pane header has a pause/resume toggle.
- While paused, edits don't trigger rebuilds. The header shows "Paused · out of date" once the source has changed since the running preview was built.
- Resuming rebuilds right away if anything changed.
- Picking a different preview or switching files while paused still rebuilds, because that's an explicit request.
- Pause lasts for the session and resets when the pane closes.

**Agent.** No new agent tools in this spec.

## Out of scope

Hot reload or state preservation across edits; preview traits (orientation, size-that-fits, color scheme); device-size or device-frame picker; multiple previews shown at once; previews in other files than the open one; static-snapshot fallback (see NO-GO); agent preview tools.

## Follow-ups

- **Hot-reload spike**, queued after Phase 0. Build with `-enable-implicit-dynamic`, compile each edit into a signed `@_dynamicReplacement` dylib, and `dlopen` it into the live guest, so `@State` survives an edit. Apple's private preview frameworks are ruled out: they need JIT or private entitlements.
