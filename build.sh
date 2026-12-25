#!/bin/bash
# Usage: ./build.sh [build|install|uninstall|clean]
set -euo pipefail
cd "$(dirname "$0")"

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
  local arch slices=()
  for arch in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -O -wmo -module-name MatrixSaver \
      -target "$arch-apple-macos11.0" -emit-library -Xlinker -bundle \
      src/*.swift -o "build/MatrixSaver-$arch"
    slices+=("build/MatrixSaver-$arch")
  done
  xcrun lipo -create "${slices[@]}" -output "$BUNDLE/Contents/MacOS/MatrixSaver"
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
