# Localization groundwork (#19)

Status: draft, 2026-12-22. Issue: blackpaw-studio/appwright#19 (Simplified Chinese).

## Goal
Make Appwright and agentkit-swift fully localizable through String Catalogs, so a community contributor can add zh-Hans (and later other languages) with a translation-only PR. We do not write translations ourselves.

## Current state
No localization at all: no catalogs, no `knownRegions`, no `defaultLocalization`. Roughly 600 host strings, 100 in AgentKitUI and 120 in AgentKit core. About a third are `String` values or code-built text that SwiftUI will not auto-localize.

## Scope
1. **agentkit-swift (0.3.0):**
   - `defaultLocalization: "en"` in Package.swift.
   - One `Localizable.xcstrings` each for AgentKit, AgentKitUI and AgentActivityModel (the widget uses its `Phase.label`).
   - `bundle: .module` on every user-facing literal, and `String(localized:bundle:)` for code-built text (presentation, errors, activity/log summaries).
   - Plurals use catalog plural variations.
   - Tag 0.3.0; Appwright pins it exactly.
2. **Appwright host:**
   - Enable `LOCALIZATION_PREFERS_STRING_CATALOGS` and `SWIFT_EMIT_LOC_STRINGS`, and set `knownRegions` (en + Base).
   - Add `Localizable.xcstrings` for the app, plus one per package with UI (EditRunKit, with `bundle: .module`).
   - Convert the String-variable and code-literal sites to `LocalizedStringResource`/`String(localized:)`. User data (project names, file names, guest notification text) stays verbatim.
   - Error `errorDescription`s, notifications, App Intent titles, and hand-built plurals become catalog plurals.
   - Add `InfoPlist.xcstrings` for usage strings (app + LiveProcess).
3. **Never localized** (model- or code-facing): agent prompts and tool descriptions/results (AgentPrompt, AgentTools, EvalPrompts, BuildFeedback, FileHistoryCompactor, AppleDocsLookup), generated templates, log identifiers, internal codes, and the hidden developer screens (Agent Eval, Lab, Diagnostics, background spike, framework probe; Evan, 2026-12-22). A shared helper used by both UI and model paths gets split, not localized.
4. **Contributor path:**
   - `docs/translating.md`: how to add a language in Xcode's catalog editor, what not to translate (placeholders, product names), and how to check it with a launch arg.
   - Translations for AgentKit-sourced strings go to agentkit-swift.
   - Reply on #19 inviting the zh-Hans PR once this ships (reply text approved separately).

## Acceptance
- **Pseudo-localization pass:** run the sim screen sweep (`scripts/sim-*-screens.sh`) under a generated `en-XA` pseudolanguage (every string wrapped in `⟦…⟧`, compiled from the catalogs and injected into the built app, launched with `-AppleLanguages "(en-XA)"`; Xcode's built-in pseudo flags garble plurals and can't prove coverage). No English-only text remains on any swept screen, except user data and the intentionally English items above.
- **English output is unchanged:** the existing unit tests, E2E and screen sweep pass in English, and the screenshots match current main.
- `swift test` in both repos still passes; SwiftPM on macOS compiles `.xcstrings` (verified in planning), so plural assertions are exact.
- **Lint:** a test or script that fails on a new `Text(someString)` / `.navigationTitle(someString)` with a non-localized `String` in UI files. It allowlists user-data sites, so regressions are caught.

## Out of scope
Any shipped translation; RTL layout work; localizing agent output (the model answers in whatever language the user writes); App Store metadata.

## Rollout
agentkit 0.3.0 PR + tag → Appwright pin bump + host conversion → pseudo-loc sweep → release → reply on #19.
