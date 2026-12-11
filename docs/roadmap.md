# Roadmap

Capability gaps in what Appwright can build, from a code/docs audit on 2026-12-10.
Status: **supported** / **unsupported** / **untested**. Specs live in `docs/specs/`.

## Done

- **Resources** (s45) — folder assets, `.xcstrings` localization compiled on device, package `resources:` with `Bundle.module`. Spec `docs/specs/2026-12-10-resources.md`. Device checks pending in `work/dist/s15-retest.md`.

## Next

- **Project import** — zip import (round-trips Share Source) and GitHub repo import.
- **Device probes** — camera, mic, photos, location, speech permission prompts are untested on device; Bluetooth and Face ID usage strings ship in the host but the agent is told they're unavailable. Test, then update `GuestFrameworks`.
- **Agent self-verification** — capture `os_log`; check whether XCTest / Swift Testing and `#Preview` can run in guest apps.
- **Signing identity research** — can the user's own signing identity grant more entitlements (App Groups, push, iCloud) or app extensions (widgets, Live Activities, share, App Intents)?
- **Metal and iPad** — try runtime `MTLDevice.makeLibrary(source:)`; check iPad support for guest apps.

## Later

- **Packages, beyond resources** — non-GitHub hosts, branch/revision pins, manifests with computed arrays or `#if`. Hard: C/ObjC targets (no on-device clang), binary XCFrameworks, third-party macros.
- **Asset catalogs and Core Data models** — need `actool` / `momc` equivalents; consider bundling precompiled variants.
- **Per-app usage strings** — guest apps can't customise permission prompt text; exports could patch the plist.
- **Export polish** — one-tap SideStore install, Release rebuild, custom icon art, crash capture for exported apps.
- **Agent app driving** — drag, pinch, long-press, system alerts.
- **Notifications** — custom sounds, actions, attachments, location triggers.

## Platform-blocked (no plan)

- Push, iCloud/CloudKit, HealthKit, HomeKit, Apple Pay, NFC inside LiveContainer (pending the signing research above).
- Breakpoints/debugger, background execution for guests, more than one guest at a time.
