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
[ "$fails" = 0 ] && echo "ok" || exit 1
