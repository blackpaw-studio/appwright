#!/usr/bin/env bash
# Tests for the toolchain content key (scripts/deps-key.sh). Run: bash scripts/tests/test_deps_key.sh
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/scripts/tests/deps_fixture.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

base="$tmp/base"; copy_key_inputs "$base"
key() { "$1/scripts/deps-key.sh" 2>/dev/null || echo "<error>"; }
K=$(key "$base")
[[ $K =~ ^[0-9a-f]{64}$ ]] || fail "key is not 64 hex: $K"

check "stable across runs" "$(key "$base")" "$K"
check "stable from another cwd" "$(cd / && key "$base")" "$K"
check "stable under another locale" "$(LANG=de_DE.UTF-8 LC_ALL='' LC_COLLATE=en_US.UTF-8 key "$base")" "$K"
touch -t 200001010000 "$base"/patches/* "$base"/scripts/build-ios.sh
check "stable after touch" "$(key "$base")" "$K"

# mutated <label> <command run inside a fresh copy>: the key of the mutated copy.
mutated() {
  local d="$tmp/m-$1"
  copy_key_inputs "$d"
  (cd "$d" && eval "$2") || { echo "<mutation failed>"; return; }
  key "$d"
}
changes() {  # changes <label> <command>
  local got; got=$(mutated "$1" "$2")
  check_ne "$1 changes the key" "$got" "$K"
  [[ $got =~ ^[0-9a-f]{64}$ ]] || fail "$1: no key: $got"
}
changes patch  'echo "+x" >> "$(ls patches/swift-*.patch | head -1)"'
changes shim   'echo "// x" >> host/Toolchain/ToolchainShim.cpp'
changes build  'echo "# x" >> scripts/build-ios.sh'
changes commit 'sed -i "" "s/\`924936d0\`/\`924936d1\`/" docs/building.md'
changes xcode  'sed -i "" "s/^DEPS_XCODE_BUILD=.*/DEPS_XCODE_BUILD=99Z99/" scripts/deps-lib.sh'
changes min-os 'sed -i "" "s/^DEPS_MIN_IOS=.*/DEPS_MIN_IOS=18.0/" scripts/deps-lib.sh'

check "prose edit keeps the key" "$(mutated prose 'echo "More prose about \`swift\`." >> docs/building.md')" "$K"
check ".DS_Store keeps the key" "$(mutated dsstore 'touch patches/.DS_Store host/Toolchain/.DS_Store')" "$K"

check "missing table row" "$(mutated norow 'sed -i "" "/^| \`cmark\` |/d" docs/building.md')" "<error>"
check "missing input file" "$(mutated nofile 'rm scripts/build-host.sh')" "<error>"
check_has "--inputs lists what was hashed" "$("$base/scripts/deps-key.sh" --inputs)" "commit cmark 924936d0"

finish
