# Translating Appwright

Appwright's text lives in String Catalogs. Adding a language is a translation-only pull request: no Swift changes.

## Add a language

1. Run `cd host && xcodegen generate`, then open `host/OnDeviceSwift.xcodeproj` in Xcode.
2. Open a catalog, click **+** at the bottom of the language list and pick your language. Translate, then repeat for
   the other catalogs.
3. Run `cd host && xcodegen generate` again, so the project picks up the new language. Never edit the project file.
4. Building in Xcode can add developer-only strings to the catalogs. Run `scripts/l10n/sync.sh`, then
   `scripts/l10n/sync.sh --check`, before committing.
5. Commit only the `.xcstrings` files.

| Catalog | What's in it |
|---|---|
| `host/Resources/Localizable.xcstrings` | The app's screens |
| `host/EditRunKit/Sources/EditRunKit/Resources/Localizable.xcstrings` | Errors, SDK download and import, signing, What's New |
| `host/ActivityUI/Activity.xcstrings` | The Live Activity, in the app and the widget |
| `host/Resources/InfoPlist.xcstrings` | The app's permission prompts |
| `host/LiveProcess/InfoPlist.xcstrings` | Permission prompts for apps running inside Appwright |
| `host/Resources/AppShortcuts.xcstrings` | The Shortcuts phrase |

### What not to translate

- Placeholders: `%@`, `%lld`, `%1$@` and the like. Keep each one; the numbered ones may move within the sentence.
- Product and tool names: Appwright, SideStore, AltStore, Xcode, SwiftUI, Claude, and names of settings values that
  come from Xcode.
- `${applicationName}` in the Shortcuts phrase.

Plurals are variations in the catalog editor: fill in every category your language uses.

## Text from agentkit-swift

The agent chat screens come from [agentkit-swift](https://github.com/blackpaw-studio/agentkit-swift): translate them in
its `AgentKit`, `AgentKitUI` and `AgentActivityModel` catalogs, with a pull request there. They **stay English until
Appwright's own catalog has the language**, and they reach Appwright when it moves to a release that includes them.

## What stays English

Text the model reads (prompts, tool descriptions and results, run logs), generated code, and the hidden developer
screens. The agent itself answers in whatever language you write to it.

Some build errors also stay English on purpose, because the AI agent reads the same text: the app's messages about a
project's `.xcstrings` files, and package setup failures.

## Check it

First set up the checkout with `scripts/fetch-deps.sh` ([CONTRIBUTING.md](../CONTRIBUTING.md)); the sync script needs
it too. Build for the simulator ([building.md](building.md), section 7b), install, and launch with your language:

```sh
xcrun simctl launch <udid> studio.blackpaw.appwright -AppleLanguages "(zh-Hans)"
```

The widget follows the simulator's system language, not the launch argument.
