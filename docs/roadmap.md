# Roadmap

Capability gaps in what Appwright can build, from a code/docs audit on 2026-12-10.
Status: **supported** / **unsupported** / **untested**. Specs live in `docs/specs/`.

## Done

- **Resources** (s45) — folder assets, `.xcstrings` localization compiled on device, package `resources:` with `Bundle.module`. Spec `docs/specs/2026-12-10-resources.md`. Device checks pending in `work/dist/s15-retest.md`.
- **Project import** (s46) — zip import (round-trips Share Source, manifest v2) and GitHub repo import (best-effort mapping + report, optional token). Spec `docs/specs/2026-12-11-project-import.md`.

- **Per-project Info.plist and app icon** ([#7](https://github.com/blackpaw-studio/appwright/issues/7)) — optional `Info.plist` (Info screen or XML) and `AppIcon.png` at the project root, merged into Run and Export, carried by zip/Share Source and read from Xcode projects. Projects can declare accessory protocols. Spec `docs/specs/2026-12-20-info-entitlements-icon.md`. Device checks pending.

## Next

- **Per-project entitlements** ([#7](https://github.com/blackpaw-studio/appwright/issues/7)) — `App.entitlements` and its export signing are built but switched off (`ProjectRootFile.offersEntitlements`) until a signer test on a phone (`samples/entitlements-probe`) shows that SideStore or another signer keeps them.
- **Device probes** — Bluetooth (CoreBluetooth) is confirmed on device and the agent is told it works. Camera, mic, photos, location and speech permission prompts are still untested on device; the Face ID usage string ships in the host but the agent is told it's unavailable. Test, then update `GuestFrameworks`.
- **Agent self-verification** — capture `os_log`; check whether XCTest / Swift Testing and `#Preview` can run in guest apps.
- **Signing identity research** — can the user's own signing identity grant more entitlements (App Groups, push, iCloud) or app extensions (widgets, Live Activities, share, App Intents)?
  - *Researched 2026-12-16, parked (the export half is built, see per-project entitlements above).* In-container guests only ever get the host's entitlements (today just `increased-memory-limit`); adding iCloud to Appwright would need every user's team to allow it and all guests would share one container. SideStore/AltStore (AltSign) only enable App Groups, Inter-App Audio and Game Center when registering App IDs, so exported apps lose iCloud, push, HealthKit and Sign in with Apple. The only route is per-app manual portal setup plus an entitlements file on export: fragile, untested with the stores. Cheaper alternative if sync is wanted: spike iCloud Drive file access through the Files picker (no entitlement; unverified inside LiveContainer).
- **Metal and iPad** — try runtime `MTLDevice.makeLibrary(source:)`; check iPad support for guest apps.

## Later

- **Import follow-ups** — keep `.lproj` folders for localized Xcode apps; read `INFOPLIST_KEY_*` build settings from projects that generate their Info.plist; "Update from GitHub" from the recorded origin; use the GitHub token for package fetches.
- **Packages, beyond resources** — non-GitHub hosts, branch/revision pins, manifests with computed arrays or `#if`. Hard: C/ObjC targets (no on-device clang), binary XCFrameworks, third-party macros.
- **Asset catalogs and Core Data models** — need `actool` / `momc` equivalents; consider bundling precompiled variants.
- **Export polish** — one-tap SideStore install, Release rebuild, crash capture for exported apps.
- **Agent app driving** — drag, pinch, long-press, system alerts.
- **Notifications** — custom sounds, actions, attachments, location triggers.

## Platform-blocked (no plan)

- Push, iCloud/CloudKit, HealthKit, HomeKit, Apple Pay, NFC inside LiveContainer (pending the signing research above).
- Breakpoints/debugger, background execution for guests, more than one guest at a time.
