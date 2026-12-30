#!/bin/sh
# Installs or updates Atlas:
#   curl -fsSL https://raw.githubusercontent.com/anishsgoel/atlas/main/scripts/get.sh | sh
# Downloads the latest release, checks its signature and puts it in /Applications.
set -eu

# The certificate every Atlas release is signed with
certificate=861ED77F093DA408F9744A3B5F3E08AC8B7BDD4E
download="${ATLAS_URL:-https://github.com/anishsgoel/atlas/releases/latest/download/Atlas.zip}"

fail() {
  echo "Atlas was not installed: $1" >&2
  exit 1
}

# Everything is in a function, so a download cut short runs nothing
main() {
  [ "$(uname -s)" = Darwin ] || fail "it only runs on macOS."
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] ||
    fail "this download is for Macs with Apple silicon (M1 or later)."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail "it needs macOS 14 or later."

  folder="${ATLAS_FOLDER:-/Applications}"
  if [ ! -w "$folder" ]; then
    folder="$HOME/Applications"
    mkdir -p "$folder"
  fi
  app="$folder/Atlas.app"
  if [ -e "$app" ]; then
    [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null)" = com.anishsgoel.atlas ] ||
      fail "another app is already at $app."
  fi

  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  echo "Downloading Atlas..."
  curl -fL --progress-bar "$download" -o "$work/Atlas.zip" || fail "the download did not finish."
  ditto -x -k "$work/Atlas.zip" "$work" || fail "the download is damaged."
  codesign --verify --deep --strict \
    -R="identifier \"com.anishsgoel.atlas\" and certificate leaf = H\"$certificate\"" \
    "$work/Atlas.app" 2>/dev/null || fail "the download's signature is not the expected one."

  # Quit the copy being replaced, if it is running
  if pkill -f "^$app/Contents/MacOS/Atlas" 2>/dev/null; then sleep 1; fi
  rm -rf "$app"
  ditto "$work/Atlas.app" "$app"
  echo "Installed Atlas in $folder."
  if [ -z "${ATLAS_NO_OPEN:-}" ]; then
    open "$app" || { sleep 2; open "$app"; }
    echo "Atlas is open."
  fi
}

main
