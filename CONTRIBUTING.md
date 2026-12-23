# Contributing to Appwright

You don't need to build the Swift and LLVM toolchain to work on the app. It is published prebuilt, and one script fetches it.

## Prerequisites

- An Apple silicon Mac with **Xcode 27.2 (build 27B52)**, selected with `sudo xcode-select -s /Applications/Xcode.app`. Check with `xcodebuild -version`. For simulator builds, also install the iOS Simulator runtime.
- `brew install zstd xcodegen`, plus Python 3, git and curl.
- Network access to GitHub. Xcode also resolves the Swift packages from there.

## Fetch the dependencies

```sh
git clone https://github.com/blackpaw-studio/appwright.git
cd appwright
scripts/fetch-deps.sh            # or --sim / --device for one of them
```

It downloads the compiler libraries and clang headers listed in `scripts/deps.json` (about 60 MB for each of device and simulator), checks their sha256, and then copies Apple's parts (macro plugins, compiler runtimes, SDK files) from your own Xcode. Those can't be redistributed, so they are never downloaded. Everything lands in `work/` and `vendor/LiveContainer/Dependencies/`, both gitignored.

The download is quick. Building the SDK slices from your Xcode is not: `--all` took 50 minutes on a busy Mac, most of it test compiles that find which SDK files are needed. It leaves about 6.5 GB in `work/`, 5.4 GB of that in `work/trace`.

Run it again after pulling. It does nothing when nothing changed.

With another Xcode build, `--any-xcode` lets you try, but the later steps assume Xcode 27.2's SDK and clang and may fail.

## Build

For the simulator (the prebuilt compiler is arm64 only, hence `ARCHS=arm64`):

```sh
cd host && xcodegen generate
xcodebuild -project OnDeviceSwift.xcodeproj -scheme OnDeviceSwift -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath ../work/build/dd ARCHS=arm64 build
```

Or open the generated `host/OnDeviceSwift.xcodeproj` and run the `OnDeviceSwift` scheme.

For your iPhone, build an unsigned IPA and install it with SideStore or AltStore Classic, which sign it with your certificate:

```sh
scripts/build-device-ipa.sh 1.0.0 --dev      # work/dist/Appwright-1.0.0-<build>.ipa
```

`host/project.yml` sets `SIGNING_TEAM_ID` to the maintainer's Apple team, which only matters for background agent runs. Set your own team ID if you want those, and leave that change out of your pull request.

## Test

```sh
(cd host/EditRunKit && swift test)                           # app logic
python3 -I -m unittest discover -s scripts/sideload/tests    # source.json generator
for t in scripts/tests/test_*.sh; do bash "$t"; done         # build and release scripts
for t in scripts/tests/test_*.py; do python3 "$t"; done      # SDK slice scripts
python3 -I scripts/l10n/lint.py                              # no user-facing text that can't be translated
```

Most logic lives in `host/EditRunKit`, so most changes can be tested without a simulator.

If you add or change text people see, or want to add a language, read [docs/translating.md](docs/translating.md).

## Send a pull request

1. Fork the repository and branch from `main`.
2. Add a test for a change in behavior, and run the tests above.
3. Write commit messages as `<type>: <description>` (`feat`, `fix`, `refactor`, `docs`, `test`, `chore`).
4. Leave out `host/EditRunKit/Package.resolved` if you didn't change a dependency; the IPA build rewrites it.
5. Open a pull request against `main` saying what changed and how you checked it. For UI changes, include a screenshot.

For anything large, [open an issue](https://github.com/blackpaw-studio/appwright/issues) first.

## "The prebuilt set is stale"

`fetch-deps.sh` says this when the toolchain inputs in your checkout don't match the published set: the source commits in `docs/building.md`, `patches/`, `host/Toolchain/`, the toolchain build scripts, or the pins in `scripts/deps-lib.sh`.

- **You didn't mean to change them:** check `git status` and `git diff main`, or update your branch from `main`.
- **You are changing the toolchain:** build it from source ([docs/building.md](docs/building.md)). Say so in your pull request; a maintainer publishes the new set before it merges.
- **You changed nothing:** [open an issue](https://github.com/blackpaw-studio/appwright/issues).

If `fetch-deps.sh` refuses because `ToolchainKit.xcframework` was built here, you have run `package-toolchain.sh` yourself. `--force` replaces your build with the published one.
