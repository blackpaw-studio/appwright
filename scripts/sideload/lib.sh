# Shared helpers for the sideload scripts (sourced, not executed).

# app_file_name <root>: APP_DISPLAY_NAME from host/project.yml with whitespace removed.
app_file_name() {
  sed -n 's/^ *APP_DISPLAY_NAME: *//p' "$1/host/project.yml" | head -1 | tr -d ' "'"'"
}

# tag_versions <tag>: prints "<marketing> <build>"; tag sN or sN-suffix -> "0.N N", anything else -> "0.0 1".
tag_versions() {
  if [[ $1 =~ ^s([0-9]+) ]]; then
    local n=$((10#${BASH_REMATCH[1]}))
    echo "0.$n $n"
  else
    echo "0.0 1"
  fi
}
