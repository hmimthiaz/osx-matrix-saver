#!/bin/bash
# Installs the latest Matrix Saver release for the current user. Run it again to update.
set -euo pipefail

REPO="https://github.com/hmimthiaz/osx-matrix-saver"
NAME="Matrix Saver.saver"
DEST_DIR="$HOME/Library/Screen Savers"

fail() {
  echo "Error: $1" >&2
  exit 1
}

# Everything runs from main, called on the last line, so a partly downloaded script does nothing.
main() {
  [ "$(uname)" = Darwin ] || fail "Matrix Saver only runs on macOS."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 11 ] || fail "Matrix Saver needs macOS 11 or later."
  [ "$(id -u)" -ne 0 ] || fail "Run this without sudo. It installs for the current user."

  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT

  local latest version
  latest=$(curl -fsSL -o /dev/null -w '%{url_effective}' "$REPO/releases/latest") ||
    fail "could not reach GitHub."
  version=${latest##*/v}
  [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "could not find the latest version."

  echo "Downloading Matrix Saver $version..."
  curl -fsSL -o "$TMP/saver.zip" "$REPO/releases/download/v$version/Matrix-Saver-$version.zip" ||
    fail "the download failed."
  ditto -x -k "$TMP/saver.zip" "$TMP" || fail "the download could not be unpacked."
  codesign --verify --strict "$TMP/$NAME" || fail "the download is damaged."

  mkdir -p "$DEST_DIR"
  rm -rf "${DEST_DIR:?}/$NAME"
  ditto "$TMP/$NAME" "$DEST_DIR/$NAME"
  killall legacyScreenSaver 2>/dev/null || true

  echo "Installed. Choose Matrix Saver in System Settings, under Screen Saver."
  echo "If it isn't listed, or still shows an older version, quit and reopen System Settings."
}

main
