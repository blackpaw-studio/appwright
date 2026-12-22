# Localization spike: simulator mechanics (#19, plan step S)

Xcode 27.2 (27B52), Swift 6.4.2, iOS 27.2 simulator (iPhone 17 Pro), 2026-12-22.
Probe: throwaway local package `host/L10nProbe`, `-l10n-probe` launch arg, `host/Resources/Localizable.xcstrings`.

## 1. en-XA injection: works
Screenshot `notes/l10n-spike/en-XA.png`: app and package-bundle strings show ⟦…⟧, plurals included (1 and 3).

1. Build for the simulator (no `en-XA` anywhere in the project; `CFBundleLocalizations` not needed).
2. Copy `Appwright.app`.
3. `notes/l10n-spike/pseudo-inject.sh Copy.app host/Resources/Localizable.xcstrings:. host/L10nProbe/Sources/L10nProbe/Resources/Localizable.xcstrings:L10nProbe_L10nProbe.bundle`
   (`pseudo.py` wraps the English values; `xcrun xcstringstool compile` keeps the table name from the file name;
   the script copies `en-XA.lproj` into each target directory.)
4. `xcrun simctl install <udid> Copy.app`: **no re-sign needed**, although `codesign --verify` reports a broken seal.
5. `xcrun simctl launch <udid> studio.blackpaw.appwright -AppleLanguages "(en-XA)"`

Not tested:
- The widget's main bundle is the `.appex`, so it likely needs its own `PlugIns/AppwrightActivity.appex/en-XA.lproj`
  plus the appex's nested package bundles.
- Several tables in one directory (`Activity`, `InfoPlist`): the script merges them into one `en-XA.lproj`, not run.
- `pseudo.py` only handles `stringUnit` and `variations` (not `substitutions` with multiple plural arguments).

## 2. Resource bundles: embedded in both
- `Appwright.app/L10nProbe_L10nProbe.bundle`
- `Appwright.app/PlugIns/AppwrightActivity.appex/L10nProbe_L10nProbe.bundle`

A flat bundle (`Info.plist`, `en.lproj`, `_CodeSignature`), named `<Package>_<Target>.bundle`.

## 3. `LocalizedStringResource` at iOS 17 (typecheck, `arm64-apple-ios17.0-simulator`)
OK: `Text`, `Button`, `Label(_:systemImage:)`, `Toggle`, `Section`, `navigationTitle`, `accessibilityLabel/Hint/Value`,
`SecureField`, `Picker`, `Menu`, `alert`, `confirmationDialog`, `ContentUnavailableView`, `ProgressView`,
`NavigationLink`, `help`.

iOS 26 only: `TextField(_:text:)`, `LabeledContent(_:value:)`. Use `String(localized:)` there.

## 4. `.stringsdata` for package targets: both emit
- xcodebuild: `<DerivedData>/Build/Intermediates.noindex/<Package>.build/Debug-iphonesimulator/<Target>-t.build/Objects-normal/arm64/<File>.stringsdata`
  (seen for AgentKit, AgentKitUI, AgentActivityModel, EditRunKit, L10nProbe). App and widget:
  `.../OnDeviceSwift.build/Debug-iphonesimulator/<Target>.build/Objects-normal/arm64/`.
  `SWIFT_EMIT_LOC_STRINGS: YES` was set in `project.yml`; whether packages emit without it was not isolated.
- plain `swift build` (no flags): `<scratch>/out/Intermediates.noindex/<Package>.build/Debug/<Target>-t.build/Objects-normal/arm64/<File>.stringsdata`
