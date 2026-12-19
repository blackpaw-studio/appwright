#!/usr/bin/env bash
# Fails if the IPA holds a file a third-party signer (BariStore, Sideloadly, ...) would choke on: a fat
# binary/archive (CAFEBABE / BEBAFECA), a Mach-O that isn't thin 64-bit little-endian (CFFAEDFE), or an `ar`
# archive / static library / object file (`!<arch>` magic, or a .a / .o name): signers that sweep every file as
# Mach-O choke on those ("endian mismatch"). Ship such files compressed and unpack them at runtime.
#
# usage: check-ipa-signable.sh <ipa>
set -euo pipefail
IPA=${1:?usage: check-ipa-signable.sh <ipa>}
[ -f "$IPA" ] || { echo "no such file: $IPA" >&2; exit 2; }
DIR=$(mktemp -d "${TMPDIR:-/tmp}/ipa-signable.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
unzip -q "$IPA" -d "$DIR"

bad=0
while IFS= read -r -d '' f; do
  case "$f" in
    *.a|*.o)
      echo "NOT SIGNABLE: ${f#"$DIR"/}: static library or object file (ship it compressed)"
      bad=$((bad + 1)); continue ;;
  esac
  [ -s "$f" ] || continue
  if [ "$(head -c 8 "$f")" = '!<arch>' ]; then   # $(...) drops the trailing newline of the 8-byte magic
    echo "NOT SIGNABLE: ${f#"$DIR"/}: ar archive (ship it compressed)"
    bad=$((bad + 1)); continue
  fi
  magic=$(head -c 4 "$f" | xxd -p)
  case "$magic" in
    cafebabe|bebafeca) reason="fat file (thin it with lipo -thin arm64)" ;;
    cffaedfe) continue ;;                                  # thin 64-bit little-endian Mach-O
    feedface|cefaedfe|feedfacf) reason="Mach-O that isn't thin 64-bit little-endian ($magic)" ;;
    *) continue ;;
  esac
  echo "NOT SIGNABLE: ${f#"$DIR"/}: $reason"
  bad=$((bad + 1))
done < <(find "$DIR" -type f -print0)

[ "$bad" -eq 0 ] && echo "ok: every Mach-O in $(basename "$IPA") is thin 64-bit, and it holds no archives"
[ "$bad" -eq 0 ]
