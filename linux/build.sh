#!/bin/bash
# Builds CodeRain, the Linux version, into build/linux, or the folder in $OUT. Runs on Ubuntu, or inside the
# image from linux/Dockerfile.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${OUT:-build/linux}"
mkdir -p "$OUT"
[ -w "${HOME:-/}" ] || export HOME=/tmp   # the compiler keeps files there, and Docker may run this as a user without a home
python3 linux/make-glyphs.py "$OUT/glyphs.pgm"
cp linux/options.py "$OUT/"
swiftc -swift-version 5 -O -wmo -parse-as-library -module-name simd \
  -emit-module -emit-module-path "$OUT/simd.swiftmodule" -emit-library -static linux/simd/simd.swift -o "$OUT/libsimd.a"
DBUS=$(pkg-config --cflags dbus-1 | sed 's/-I/-Xcc -I/g')
# Swift links threads itself and does not know -pthread.
SDL=$(pkg-config --libs --static sdl3 | sed 's/-pthread//g')
swiftc -swift-version 5 -O -wmo -static-stdlib -module-name CodeRain -I linux/CSystem $DBUS -I "$OUT" -L "$OUT" \
  src/{Flight,Shot,Structures,Glyph,Shows,Settings}.swift linux/src/*.swift \
  -lsimd -lGLESv2 -ldbus-1 $SDL -o "$OUT/coderain"
echo "Built $OUT/coderain"
