#!/usr/bin/env bash
# Tests for the release/version helpers in scripts/sideload/lib.sh. Run: bash scripts/tests/test_tag_versions.sh
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/scripts/sideload/lib.sh"
fails=0
check() {  # check <label> <got> <want>
  [ "$2" = "$3" ] || { echo "FAIL $1: got '$2', want '$3'"; fails=$((fails+1)); }
}
info() { release_info "$1" 2>/dev/null || echo "<error>"; }
check "public"      "$(info v1.1.0)"          "1.1.0 public -"
check "dev"         "$(info v1.1.0-dev.61)"   "1.1.0 dev 61"
check "legacy v"    "$(info v1.0+45)"         "1.0 public 45"
check "legacy s"    "$(info s11)"             "0.11 dev 11"
check "legacy s sfx" "$(info s11-hotfix)"     "0.11 dev 11"
for bad in gate0 v1.0 v1+45 v1.0+ v1.0+4a 1.0.0 v1.1.0-rc1 v1.1.0-dev. v1.1.0-dev.x "" ../x; do check "bad '$bad'" "$(info "$bad")" "<error>"; done
check "tag_versions dev"    "$(tag_versions v1.1.0-dev.61)" "1.1.0 61"
check "tag_versions public" "$(tag_versions v1.1.0 2>/dev/null || echo '<error>')" "<error>"
check "release_tag public"  "$(release_tag 1.1.0 public 61)" "v1.1.0"
check "release_tag dev"     "$(release_tag 1.1.0 dev 61)" "v1.1.0-dev.61"
check "release_tag 2-part"  "$(release_tag 1.1 dev 61 2>/dev/null || echo '<error>')" "<error>"
check "ipa_name" "$(ipa_name Appwright 1.1.0 61)" "Appwright-1.1.0-61.ipa"

# highest_build: tags (old and new forms) plus history files; public tags carry no build.
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
echo '[{"version":"1.0","buildVersion": "60"}]' > "$tmp/a.json"
echo '[{"version":"1.0.0","buildVersion": "62"},{"buildVersion": "59"}]' > "$tmp/b.json"
check "tags only"    "$(printf 'v1.0+47\nv1.0+53\nv1.1.0\nstage6-pass\n' | highest_build)" "53"
check "dev tag"      "$(printf 'v1.0+53\nv1.1.0-dev.61\n' | highest_build)" "61"
check "history wins" "$(printf 'v1.0+53\nv1.1.0-dev.61\n' | highest_build "$tmp/a.json" "$tmp/b.json")" "62"
check "empty"        "$(printf '' | highest_build)" "0"
check "numeric sort" "$(printf 'v1.0+9\nv1.0+100\n' | highest_build)" "100"

# dist_builds / history_build_for / next_build against fake files.
d="$tmp/dist"; mkdir -p "$d"
touch "$d/Appwright-1.1.0-61.ipa" "$d/Appwright-1.1.0-62.ipa" "$d/Appwright-1.2.0-70.sha" "$d/Appwright-v1.0-45.ipa" "$d/Appwright-1.1.0-61.xcarchive" "$d/ToolchainKit.xcframework"
check "dist_builds version" "$(dist_builds "$d" 1.1.0 | tr '\n' ' ')" "61 62 "
check "dist_builds legacy"  "$(dist_builds "$d" 1.0 | tr '\n' ' ')" "45 "
check "dist_builds all"     "$(dist_builds "$d" | tr '\n' ' ')" "45 61 62 70 "
check "dist_builds none"    "$(dist_builds "$tmp/nope" 1.1.0)" ""
echo '[{"version":"1.1.0","buildVersion":"62"},{"version":"1.0.0","buildVersion":"59"}]' > "$tmp/pub.json"
check "history_build_for"   "$(history_build_for "$tmp/pub.json" 1.0.0)" "59"
check "history_build_for missing" "$(history_build_for "$tmp/pub.json" 9.9.9)" ""
check "history_build_for no file" "$(history_build_for "$tmp/none.json" 1.0.0)" ""
r="$tmp/repo"; mkdir -p "$r/sideload" "$r/work/dist" "$r/host"; git -C "$r" init -q
echo '[{"buildVersion": "60"}]' > "$r/sideload/versions.json"
check "next_build committed" "$(next_build "$r")" "61"
touch "$r/work/dist/Appwright-1.1.0-64.ipa"
check "next_build sees local IPA" "$(next_build "$r")" "65"
rm "$r/work/dist/Appwright-1.1.0-64.ipa"; touch "$r/work/dist/Appwright-1.1.0-66.sha"
check "next_build sees local .sha" "$(next_build "$r")" "67"

# build-device-ipa.sh refuses a repeated/lower build before doing any work.
cp -R "$ROOT/scripts" "$r/"; cp "$ROOT/host/project.yml" "$r/host/"
out=$("$r/scripts/build-device-ipa.sh" 1.1.0 --dev --build 66 2>&1); rc=$?
[ "$rc" = 2 ] && [[ $out == *"--force-build"* ]] || { echo "FAIL build refuses lower build: rc=$rc $out"; fails=$((fails+1)); }

# publish.sh build resolution (runs against the copied scripts; fails before any network use).
pub() { (cd "$r" && SIDELOAD_PUBLIC_BASE=https://apps.blackpaw.studio scripts/sideload/publish.sh "$@" 2>&1); }
mkdir -p "$r/site/screenshots" "$r/site/add" "$r/site/badges"
touch "$r/site/index.html" "$r/site/app-icon.png" "$r/site/privacy.html" "$r/site/screenshots/a.png" "$r/site/add/a.html" "$r/site/badges/a.svg" "$r/sideload/icon.png"
echo '[]' > "$r/sideload/versions-public.json"
rm -f "$r/work/dist/"*; touch "$r/work/dist/Appwright-1.1.0-61.ipa" "$r/work/dist/Appwright-1.1.0-62.ipa"
out=$(pub v1.1.0 notes --dry-run); [[ $out == *"61,62"* && $out == *"--build N"* ]] || { echo "FAIL public tag with 2 IPAs: $out"; fails=$((fails+1)); }
out=$(pub v1.1.0 notes --build 61 --dry-run); [[ $out == *"publishing Appwright 1.1.0 (61) from"*"Appwright-1.1.0-61.ipa"* ]] || { echo "FAIL --build 61 not printed/used: $out"; fails=$((fails+1)); }
echo '[{"version":"1.1.0","buildVersion":"61"}]' > "$r/sideload/versions-public.json"
out=$(pub --github-release-only v1.1.0 notes --dry-run); [[ $out == *"(61) from"* && $out != *"-62.ipa"* ]] || { echo "FAIL gh-only should use history build 61, not newest IPA: $out"; fails=$((fails+1)); }
out=$(pub --github-release-only v1.9.0 notes --dry-run); [[ $out == *"no 1.9.0 entry"* ]] || { echo "FAIL gh-only without history entry: $out"; fails=$((fails+1)); }
touch "$r/work/dist/Appwright-v1.0-45.ipa"
out=$(pub --github-release-only v1.0+45 notes --dry-run); [[ $out == *"Appwright-v1.0-45.ipa"* ]] || { echo "FAIL legacy IPA name fallback: $out"; fails=$((fails+1)); }

[ "$fails" = 0 ] && echo "ok" || exit 1
