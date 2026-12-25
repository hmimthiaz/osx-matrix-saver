#!/bin/bash
# Usage: ./build.sh [build|install|uninstall|clean]
set -euo pipefail
cd "$(dirname "$0")"
source ./config.sh

NAME="Matrix Saver"
BUNDLE="build/$NAME.saver"
DEST="$HOME/Library/Screen Savers/$NAME.saver"

# Swift has no -D flags with values, so config.sh becomes a small Swift file.
write_config() {
  cat > build/Config.swift <<EOF
import CoreGraphics

enum Config {
    static let cellWidth: CGFloat = $CELL_WIDTH
    static let sizeVariation: Float = $SIZE_VARIATION
    static let speed: Float = $SPEED
    static let trail = SIMD3<Float>($TRAIL)
}
EOF
}

build() {
  if ! xcode-select -p >/dev/null 2>&1; then
    echo "Apple's Command Line Tools are missing. Run: xcode-select --install"
    exit 1
  fi
  rm -rf "$BUNDLE"
  mkdir -p "$BUNDLE/Contents/MacOS"
  cp src/Info.plist "$BUNDLE/Contents/Info.plist"
  write_config
  local arch slices=()
  for arch in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -O -wmo -module-name MatrixSaver \
      -target "$arch-apple-macos11.0" -emit-library -Xlinker -bundle \
      src/MatrixSaverView.swift build/Config.swift -o "build/MatrixSaver-$arch"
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
