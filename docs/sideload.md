# Sideload source (SideStore / AltStore Classic)

One source URL in SideStore or AltStore Classic; each published build shows up as an update. `source.json` is in the AltStore
format both stores read, and `downloadURL` points at the IPA (`<Name>-<tag>.ipa` locally, `<Name>-<version>-<build>.ipa` published).
AltStore PAL is not supported: it installs only Apple-notarized apps. EU users can install AltStore Classic through PAL,
then Appwright through Classic.

## Versions

`scripts/build-device-ipa.sh <X.Y.Z> --dev|--public` sets the SemVer version and the next build number on the app and
every appex (details under Public release). Builds must strictly increase: the generator rejects a build lower than the
newest published one, and re-publishing the same build replaces it.

The display name is the single setting `APP_DISPLAY_NAME` in `host/project.yml`. It feeds
`CFBundleDisplayName` and the IPA file name (`<Name>-<version>-<build>.ipa`).

## Publish

```sh
scripts/build-device-ipa.sh 1.1.0 --dev    # run in the background (it self-queues under heavy); prints the tag, e.g. v1.1.0-dev.61
export AWS_ACCESS_KEY_ID=… AWS_SECRET_ACCESS_KEY=… R2_ENDPOINT=… SIDELOAD_BUCKET=… SIDELOAD_PUBLIC_BASE=…
scripts/sideload/publish.sh v1.1.0-dev.61 "What changed in this build"
git add sideload/versions.json && git commit -m "chore: Dev source publishes 1.1.0 (61)"
```

`publish.sh` reads these environment variables (documented in its header); supply them however you like.
With 1Password, copy `scripts/sideload/.env.op.local.example` to the gitignored `scripts/sideload/.env.op.local`,
fill in your own `op://<vault>/<item>/<field>` references, and run:

```sh
op run --env-file=scripts/sideload/.env.op.local -- scripts/sideload/publish.sh v1.1.0-dev.61 "What changed in this build"
```

`publish.sh` uploads the IPA to `<prefix>/ipa/`, the icon to `<prefix>/icon.png`, the site pages under `site/`
(`privacy.html`, `screenshots/*`, the `add/*.html` redirect pages and `badges/**/*.svg`, each with its content type) to the
same paths under `<prefix>/`, and `source.json` last (`Cache-Control: no-cache`). It checks with curl that the IPA (and its
size) and every site file return 200 (images also by size) before it uploads `source.json`, then that `source.json` returns 200.
`publish.sh --site-only [--dry-run]` uploads and verifies just the site pages, with no tag or IPA, and leaves the IPA,
`source.json` and the history alone. The prefix and keys are never printed; logs
show `<prefix>`. `sideload/versions.json` (committed) is the history of past entries and is
rewritten only after verification passes.

### One base for every URL

`SIDELOAD_PUBLIC_BASE` is the only base. `sourceURL`, each `downloadURL`, `iconURL` and the screenshot URLs
(`<base>/screenshots/<file>`) are all built from it, and its path, if any, is the object key prefix in the bucket.
`website` in `source.json` is plain metadata (`SIDELOAD_WEBSITE`, default `https://apps.blackpaw.studio`) and does not feed any URL.
On the private dev channel (any base with a path prefix) the generated `source.json` also keeps every app already in the live dev `source.json` whose bundle ID isn't Appwright's, verbatim, plus the live news items whose `appID` belongs to those apps (`make_source.py` fetches `<base>/source.json` as a preflight; a 404 on the first publish means none). Just before the final `source.json` upload, `publish_source.py` re-reads it over S3, merges again and writes it with `If-Match <etag>` (`If-None-Match: *` when absent), retrying up to 3 times on a concurrent change, then aborting. `publish.sh` passes `--channel public` for a base with no path prefix, otherwise `--channel dev`; only `dev` ever merges. Any other fetch or parse failure aborts before upload. The public source is Appwright only and never reads the live dev file. A dry run on the dev channel makes that one read-only GET.

- **Public release:** `SIDELOAD_PUBLIC_BASE=https://apps.blackpaw.studio`, with no prefix. The R2 bucket root is served through
  that custom domain, so the source is `https://apps.blackpaw.studio/source.json`.
- **Private test channel:** the existing unlisted r2.dev URL with its secret prefix stays as Evan's own test channel.

### Public release (1.0)

Versions are SemVer `MAJOR.MINOR.PATCH` (`CFBundleShortVersionString`, e.g. `1.1.0`) plus a monotonic integer build
(`CFBundleVersion`, e.g. `61`); the app's Settings shows `1.1.0 (61)`. SideStore/AltStore compare both, so a build number
is never reused or lowered. `build-device-ipa.sh` picks the next one: one more than the highest build in the local and
origin tags (`v1.0+N` legacy, `vX.Y.Z-dev.N`) and in `sideload/versions.json` / `versions-public.json` (public tags
`vX.Y.Z` carry no build, so the history files are what record public builds). `--build N` overrides it. Tags: public
`vX.Y.Z` (the GitHub release), dev `vX.Y.Z-dev.N`. Old `v1.0+N` tags stay as they are. The IPA is
`work/dist/<Name>-<version>-<build>.ipa`; the object key `ipa/<Name>-<version>-<build>.ipa` matches. For a public tag
`publish.sh` uses the one IPA of that version in `work/dist`; if there are several it refuses and lists them, and you pick the tested one with `--build N` (`--github-release-only` takes the build from `versions-public.json`). `--build N` on the build script below the next free number is refused unless you add `--force-build`, which exists only for deliberate rebuilds of an unpublished number. Dev tags are only names: nothing creates them.
A dev tag on the public base, or a public tag on a dev base, is refused. Legacy `sN` tags (version `0.N`, build `N`) still work.

The public source keeps its own history so the private channel's `sideload/versions.json` is untouched:
`SIDELOAD_HISTORY` (default `sideload/versions.json`) and `SIDELOAD_MAX_VERSIONS` (default 5) select it.

```sh
scripts/build-device-ipa.sh 1.1.0 --public   # run in the background
op run --env-file=scripts/sideload/.env.op.public.local -- scripts/sideload/publish.sh v1.1.0 "Release notes" --build 61   # --build only needed when several 1.1.0 IPAs exist
git add sideload/versions-public.json && git commit -m "chore: public source publishes 1.1.0 (61)"
```

`op run` lets values in the env file win over variables set on the command line (verified), so
`SIDELOAD_PUBLIC_BASE=… op run --env-file=.env.op.local …` would not override the base. Copy
`scripts/sideload/.env.op.public.local.example` to the gitignored `.env.op.public.local`: it is the same 1Password
references as `.env.op.local` plus `SIDELOAD_PUBLIC_BASE=https://apps.blackpaw.studio`,
`SIDELOAD_HISTORY=sideload/versions-public.json` and `SIDELOAD_MAX_VERSIONS=1`.

Dry run (no uploads, prints `source.json`; a base with or without a path works):

```sh
SIDELOAD_PUBLIC_BASE=https://pub-example.r2.dev/prefix scripts/sideload/publish.sh v1.1.0-dev.61 "notes" --dry-run
```

`appPermissions` (entitlements, privacy strings) is derived from the built IPA by
`scripts/sideload/make_source.py`: the union over the app and all appexes, excluding
`application-identifier` and `com.apple.developer.team-identifier`. AltStore refuses to
install when it disagrees with the binary, so never edit it by hand.

Tests: `python3 -I -m unittest discover -s scripts/sideload/tests` and `bash scripts/tests/test_tag_versions.sh`.

## Add the source in SideStore or AltStore Classic

1. SideStore → Sources → `+`, or AltStore → Browse → Sources → `+`.
2. Paste `<SIDELOAD_PUBLIC_BASE>/source.json`. For the public release that is `https://apps.blackpaw.studio/source.json`; the
   private test channel's secret path is its access control, so don't share it.
3. Open the source, install the app. New builds appear under Updates after the store refreshes sources.

### Signing certificate

Run signs guest apps with a certificate you give Appwright, in Settings → Signing & Runtime: Import from SideStore, Import from
AltStore (`altstore-classic://certificate`, unverified on a device until the first test), or Import .p12 File…. The store that
installed Appwright is listed first.

`sideload/icon.png` is the 1024 px app icon, generated by `docs/icon/gen_icons.py`.

## Download metrics

`scripts/sideload/downloads.py [--days N]` prints per-day request and distinct-IP counts for the public source (`/ipa/*.ipa`, `/source.json`, landing page) from the Cloudflare GraphQL Analytics API (`httpRequestsAdaptiveGroups`, read-only, host from `SIDELOAD_PUBLIC_BASE`, status 200/206 only). Copy `scripts/sideload/.env.op.analytics.local.example` to `.env.op.analytics.local` (gitignored) with a token that has Zone:Read + Analytics:Read, then run `op run --env-file=scripts/sideload/.env.op.analytics.local -- scripts/sideload/downloads.py --days 30`. Lookback on this zone's plan is 30 days (`--days` is clamped). A "download" is one distinct client IP per day per IPA, which collapses the many ranged 206 requests of a single fetch; it is an estimate (Cloudflare samples adaptive data, days are UTC, re-downloads from one IP the same day count once). Source.json distinct IPs approximate users with the source added.
