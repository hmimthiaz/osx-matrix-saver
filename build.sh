#!/bin/bash
# Usage: ./build.sh [build|install|uninstall|clean]
set -euo pipefail
cd "$(dirname "$0")"
source ./config.sh

NAME="Matrix Saver"
BUNDLE="build/$NAME.saver"
DEST="$HOME/Library/Screen Savers/$NAME.saver"

build() {
  if ! xcode-select -p >/dev/null 2>&1; then
    echo "Apple's Command Line Tools are missing. Run: xcode-select --install"
    exit 1
  fi
  rm -rf "$BUNDLE"
  mkdir -p "$BUNDLE/Contents/MacOS"
  cp src/Info.plist "$BUNDLE/Contents/Info.plist"
  xcrun clang++ -std=gnu++17 -fobjc-arc -O2 -bundle \
    -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 \
    -DRAIN_CELL_WIDTH="$CELL_WIDTH" \
    "-DRAIN_SPEED_STR=\"$SPEED\"" \
    "-DRAIN_COLOUR_STR=\"$TRAIL\"" \
    -framework Cocoa -framework ScreenSaver -framework Metal -framework QuartzCore \
    src/MatrixSaverView.mm -o "$BUNDLE/Contents/MacOS/MatrixSaver"
  codesign --force --sign - "$BUNDLE"
  echo "Built $BUNDLE"
}

case "${1:-build}" in
  build) build ;;
  install)
    build
    mkdir -p "$HOME/Library/Screen Savers"
    rm -rf "$DEST"
    cp -R "$BUNDLE" "$DEST"
    killall legacyScreenSaver 2>/dev/null || true
    echo "Installed. Choose \"$NAME\" in System Settings, under Screen Saver." ;;
  uninstall)
    rm -rf "$DEST"
    killall legacyScreenSaver 2>/dev/null || true
    echo "Removed $NAME." ;;
  clean) rm -rf build ;;
  *) echo "Usage: ./build.sh [build|install|uninstall|clean]"; exit 1 ;;
esac
