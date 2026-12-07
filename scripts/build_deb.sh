#!/usr/bin/env bash
# Builds the Linux release bundle and packages it as dist/apolo_<version>_amd64.deb
# Install:   sudo apt install ./dist/apolo_<version>_amd64.deb
# Uninstall: sudo apt remove apolo
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="$(grep -E '^version:' pubspec.yaml | sed -E 's/version:[[:space:]]*([0-9.]+).*/\1/')"
ARCH="amd64"
PKG="apolo"
STAGE="build/deb/${PKG}_${VERSION}_${ARCH}"
OUT="dist/${PKG}_${VERSION}_${ARCH}.deb"

echo "==> flutter build linux --release (v${VERSION})"
flutter build linux --release

BUNDLE="build/linux/x64/release/bundle"
[ -x "$BUNDLE/apolo" ] || { echo "No se encontró $BUNDLE/apolo"; exit 1; }

rm -rf "$STAGE"
mkdir -p "$STAGE/DEBIAN" "$STAGE/opt/apolo" "$STAGE/usr/bin" \
         "$STAGE/usr/share/applications" \
         "$STAGE/usr/share/icons/hicolor/512x512/apps" \
         "$STAGE/usr/share/icons/hicolor/scalable/apps"

cp -r "$BUNDLE"/. "$STAGE/opt/apolo/"
ln -s /opt/apolo/apolo "$STAGE/usr/bin/apolo"

cp iconos-svg/app/icono-app.svg "$STAGE/usr/share/icons/hicolor/scalable/apps/apolo.svg"
cp android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png \
   "$STAGE/usr/share/icons/hicolor/512x512/apps/apolo.png"

cat > "$STAGE/usr/share/applications/mx.com.softwarescobedo.apolo.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Apolo
Comment=Escucha música
Exec=/opt/apolo/apolo %U
Icon=apolo
Terminal=false
Categories=Audio;AudioVideo;Player;
StartupWMClass=mx.com.softwarescobedo.apolo
EOF

SIZE_KB="$(du -sk "$STAGE" | cut -f1)"
cat > "$STAGE/DEBIAN/control" <<EOF
Package: ${PKG}
Version: ${VERSION}
Architecture: ${ARCH}
Maintainer: Software Escobedo
Installed-Size: ${SIZE_KB}
Depends: libgtk-3-0 | libgtk-3-0t64, libmpv2 | libmpv1
Section: sound
Priority: optional
Description: Apolo - reproductor de música
 Cliente de música para escritorio Linux.
EOF

mkdir -p dist
dpkg-deb --build --root-owner-group "$STAGE" "$OUT"
echo "==> Listo: $OUT"
