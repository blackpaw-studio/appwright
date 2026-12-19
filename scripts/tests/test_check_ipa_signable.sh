#!/usr/bin/env bash
# Tests for scripts/check-ipa-signable.sh against synthetic IPAs. Run: bash scripts/tests/test_check_ipa_signable.sh
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/scripts/check-ipa-signable.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/check-ipa-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fails=0

# make_ipa <name> <setup function>: builds Payload/App.app, runs the setup in it, zips to $WORK/<name>.ipa
make_ipa() {
  local name=$1 setup=$2 app="$WORK/$1/Payload/App.app"
  mkdir -p "$app/ResourceDir"
  printf '\xcf\xfa\xed\xfe rest of a thin macho' > "$app/App"
  "$setup" "$app"
  (cd "$WORK/$name" && zip -qr "$WORK/$name.ipa" Payload)
}
# expect <name> <pass|fail> [output substring]
expect() {
  local out status=0
  out=$("$CHECK" "$WORK/$1.ipa" 2>&1) || status=$?
  case "$2:$status" in
    pass:0|fail:1) ;;
    *) echo "FAIL $1: wanted $2, exit $status: $out"; fails=$((fails+1)); return ;;
  esac
  [ -z "${3:-}" ] || [[ $out == *"$3"* ]] || { echo "FAIL $1: output lacks '$3': $out"; fails=$((fails+1)); }
}

clean()        { printf 'packed' > "$1/ResourceDir/libclang_rt.ios.a.lzfse"; }
ar_archive()   { clean "$1"; printf '!<arch>\nrest' > "$1/ResourceDir/libclang_rt.ios.a"; }
renamed_ar()   { clean "$1"; printf '!<arch>\nrest' > "$1/ResourceDir/runtime.bin"; }
dot_a()        { clean "$1"; printf 'plain text' > "$1/ResourceDir/libfoo.a"; }
dot_o()        { clean "$1"; printf 'plain text' > "$1/out.o"; }
fat_macho()    { clean "$1"; printf '\xca\xfe\xba\xbe rest' > "$1/Fat"; }
empty_dot_a()  { clean "$1"; : > "$1/ResourceDir/empty.a"; }

make_ipa clean clean;             expect clean pass
make_ipa ar ar_archive;           expect ar fail "libclang_rt.ios.a"
make_ipa renamed renamed_ar;      expect renamed fail "runtime.bin"
make_ipa dota dot_a;              expect dota fail "libfoo.a"
make_ipa doto dot_o;              expect doto fail "out.o"
make_ipa fat fat_macho;           expect fat fail "fat file"
make_ipa emptya empty_dot_a;      expect emptya fail "empty.a"

[ "$fails" = 0 ] && echo "ok" || exit 1
