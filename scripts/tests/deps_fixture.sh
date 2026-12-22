# Shared fixtures for the prebuilt-dependency shell tests. Source after setting ROOT.
fails=0
check() {  # check <label> <got> <want>
  [ "$2" = "$3" ] || { echo "FAIL $1: got '$2', want '$3'"; fails=$((fails+1)); }
}
check_ne() {  # check_ne <label> <got> <unwanted>
  [ "$2" != "$3" ] || { echo "FAIL $1: got '$2', which should differ"; fails=$((fails+1)); }
}
check_has() {  # check_has <label> <text> <substring>
  [[ $2 == *"$3"* ]] || { echo "FAIL $1: '$3' not in: $2"; fails=$((fails+1)); }
}
fail() { echo "FAIL $1"; fails=$((fails+1)); }
finish() { [ "$fails" = 0 ] && echo "ok" || exit 1; }

# copy_key_inputs <dest>: the files the content key covers, plus the key scripts.
copy_key_inputs() {
  mkdir -p "$1/scripts" "$1/docs" "$1/host"
  cp "$ROOT"/scripts/{deps-lib.sh,deps-key.sh,build-host.sh,build-ios.sh,package-toolchain.sh} "$1/scripts/"
  cp -R "$ROOT/patches" "$1/patches"
  cp -R "$ROOT/host/Toolchain" "$1/host/Toolchain"
  cp "$ROOT/docs/building.md" "$1/docs/"
}
