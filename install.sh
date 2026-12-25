#!/bin/bash
# Installs the latest Matrix Saver release for the current user. Run it again to update.
set -euo pipefail

# Update both for each release, using the lines that ./build.sh package prints.
VERSION="2.0.1"
SHA256="3a492dac3f8a9d9e47c80c82646c60180649474485066b431ed616cfd61d5df0"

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

  echo "Downloading Matrix Saver $VERSION..."
  curl -fsSL -o "$TMP/saver.zip" "$REPO/releases/download/v$VERSION/Matrix-Saver-$VERSION.zip" ||
    fail "the download failed."
  echo "$SHA256  $TMP/saver.zip" | shasum -a 256 -c - >/dev/null 2>&1 ||
    fail "the download does not match its checksum, so nothing was installed."
  ditto -x -k "$TMP/saver.zip" "$TMP" || fail "the download could not be unpacked."

  mkdir -p "$DEST_DIR"
  rm -rf "${DEST_DIR:?}/$NAME"
  ditto "$TMP/$NAME" "$DEST_DIR/$NAME"
  killall legacyScreenSaver 2>/dev/null || true

  echo "Installed. Choose Matrix Saver in System Settings, under Screen Saver."
  echo "If it isn't listed, or still shows an older version, quit and reopen System Settings."
}

main
