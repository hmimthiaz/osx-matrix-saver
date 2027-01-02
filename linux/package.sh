#!/bin/bash
# Builds CodeRain and makes a .deb of it in build/, for the kind of processor this runs on. Run it inside the
# Debian 12 image from linux/Dockerfile, as programs built there also run on newer systems.
set -euo pipefail
cd "$(dirname "$0")/.."
ARCH=$(dpkg --print-architecture)
export OUT="build/package-$ARCH"
./linux/build.sh
VERSION=$("$OUT/coderain" --version | cut -d' ' -f2)
ROOT=$(mktemp -d)
chmod 755 "$ROOT"
trap 'rm -r "$ROOT"' EXIT

PLACE="$ROOT/usr/lib/coderain"
install -D -m 755 "$OUT/coderain" "$PLACE/coderain"
strip "$PLACE/coderain"
install -m 644 "$OUT/glyphs.pgm" linux/options.py "$PLACE/"
mkdir -p "$ROOT/usr/bin" "$ROOT/DEBIAN"
ln -s ../lib/coderain/coderain "$ROOT/usr/bin/coderain"
install -D -m 644 linux/coderain.png "$ROOT/usr/share/icons/hicolor/256x256/apps/coderain.png"
install -D -m 644 -t "$ROOT/usr/share/applications" linux/coderain.desktop linux/coderain-options.desktop
DOC="$ROOT/usr/share/doc/coderain"
install -D -m 644 linux/copyright "$DOC/copyright"
sed -n '2,/\*\//p' /usr/local/include/SDL3/SDL.h | sed '$d' > "$DOC/SDL-license.txt"
install -m 644 /usr/share/swift/LICENSE.txt "$DOC/Swift-license.txt"
install -m 644 linux/licences/*.txt "$DOC/"
install -m 644 /usr/share/doc/fonts-noto-cjk-extra/copyright "$DOC/Noto-license.txt"
chmod 644 "$DOC"/*

cat > "$ROOT/DEBIAN/control" <<END
Package: coderain
Version: $VERSION
Architecture: $ARCH
Maintainer: Imthiaz Rafiq <hmimthiaz@users.noreply.github.com>
Installed-Size: $(du -k -s "$ROOT/usr" | cut -f1)
Depends: libc6 (>= 2.35), libstdc++6 (>= 12), libgcc-s1, libdbus-1-3, libegl1, libgles2, libgl1-mesa-dri, python3, python3-gi, gir1.2-gtk-4.0
Recommends: ca-certificates, libwayland-client0, libwayland-cursor0, libwayland-egl1, libxkbcommon0, libdecor-0-0, libx11-6, libx11-xcb1, libxcursor1, libxext6, libxfixes3, libxi6, libxrandr2, libxss1
Section: x11
Priority: optional
Homepage: https://github.com/hmimthiaz/osx-matrix-saver
Description: 3D falling green code screensaver
 Flies through the rain on every display, with corridors, a city, exploding
 boxes, typed messages, the time and a rare slow-motion bullet. On GNOME it can
 start by itself when the computer is left alone.
END
DEB="build/coderain_${VERSION}_$ARCH.deb"
dpkg-deb --root-owner-group -Zxz --build "$ROOT" "$DEB"
