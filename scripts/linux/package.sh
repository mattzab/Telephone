#!/usr/bin/env bash
# Packages a self-contained amd64 build of Telephone for Linux.
#
#   scripts/linux/package.sh [VERSION]
#
# Produces in dist/:
#   Telephone-VERSION-x86_64.AppImage        single-file app: Swift runtime, PJSIP and GTK 4 bundled
#   telephone-VERSION-linux-x86_64.tar.gz     telephone binary (Swift runtime and PJSIP linked in
#                                             statically), .desktop file, icon, and the apt deps list
#
# Run it on the oldest distribution you want to support (CI uses Ubuntu 24.04 in the
# swift:6.4.3-noble image). Needs the build dependencies from scripts/linux/build.sh plus
# curl, file and patchelf for linuxdeploy.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

VERSION="${1:-$(git describe --tags --always 2>/dev/null || echo dev)}"
VERSION="${VERSION#v}"
ARCH=x86_64
TARNAME="telephone-${VERSION%-linux}-linux-$ARCH"   # no "linux-linux" for v*-linux tags
DIST="$ROOT/dist"
WORK="$ROOT/.build-package"
TOOLS="$WORK/tools"
export APPIMAGE_EXTRACT_AND_RUN=1   # linuxdeploy runs without FUSE (containers, CI)

rm -rf "$WORK/AppDir" "$WORK/tarball" && mkdir -p "$DIST" "$TOOLS"

"$ROOT/scripts/linux/build-pjsip.sh"
export PKG_CONFIG_PATH="$ROOT/ThirdParty/PJSIP-Linux/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

# The Swift standard library and Foundation are linked statically, so the binary has no
# dependency on a Swift toolchain; PJSIP is a static library already.
swift build -c release --product telephone --static-swift-stdlib
BIN="$(swift build -c release --show-bin-path)/telephone"
strip -o "$WORK/telephone" "$BIN"
echo "Binary: $(du -h "$WORK/telephone" | cut -f1)"

# --- Tarball -----------------------------------------------------------------------------
T="$WORK/tarball/$TARNAME"
install -Dm755 "$WORK/telephone" "$T/bin/telephone"
install -Dm644 Linux/Resources/com.tlphn.Telephone.desktop "$T/share/applications/com.tlphn.Telephone.desktop"
install -Dm644 Linux/Resources/com.tlphn.Telephone.svg "$T/share/icons/hicolor/scalable/apps/com.tlphn.Telephone.svg"
scripts/linux/install-tray-icons.sh "$T/share/icons"
install -Dm644 LICENSE "$T/LICENSE"
cat > "$T/README.txt" <<TXT
Telephone $VERSION for Linux (amd64)

The Swift runtime and PJSIP are linked into bin/telephone. It still needs GTK 4,
ALSA, Opus and OpenSSL 3 from the system. On Debian 13 / Ubuntu 24.04 or newer:

  sudo apt install libgtk-4-1 libasound2t64 libopus0 libssl3t64

(on Debian 12 / Ubuntu 22.04 the names are libasound2 and libssl3; GTK 4.6+ is needed).

Install for the current user:

  cp -r bin share ~/.local/

Prefer the AppImage if you don't want to install anything: it bundles GTK too.
TXT
tar -C "$WORK/tarball" -czf "$DIST/$TARNAME.tar.gz" "$TARNAME"

# --- AppImage ----------------------------------------------------------------------------
fetch() { [ -x "$TOOLS/$1" ] || { curl -fsSL -o "$TOOLS/$1" "$2"; chmod +x "$TOOLS/$1"; }; }
fetch linuxdeploy-x86_64.AppImage \
    https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-x86_64.AppImage
fetch linuxdeploy-plugin-gtk.sh \
    https://raw.githubusercontent.com/linuxdeploy/linuxdeploy-plugin-gtk/master/linuxdeploy-plugin-gtk.sh
fetch appimagetool-x86_64.AppImage \
    https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage

APPDIR="$WORK/AppDir"
install -Dm755 "$WORK/telephone" "$APPDIR/usr/bin/telephone"
install -Dm644 Linux/Resources/com.tlphn.Telephone.desktop "$APPDIR/usr/share/applications/com.tlphn.Telephone.desktop"
install -Dm644 Linux/Resources/com.tlphn.Telephone.svg "$APPDIR/usr/share/icons/hicolor/scalable/apps/com.tlphn.Telephone.svg"
scripts/linux/install-tray-icons.sh "$APPDIR/usr/share/icons"

export PATH="$TOOLS:$PATH" DEPLOY_GTK_VERSION=4 NO_STRIP=1
"$TOOLS/linuxdeploy-x86_64.AppImage" --appdir "$APPDIR" \
    --executable "$APPDIR/usr/bin/telephone" \
    --desktop-file "$APPDIR/usr/share/applications/com.tlphn.Telephone.desktop" \
    --icon-file "$APPDIR/usr/share/icons/hicolor/scalable/apps/com.tlphn.Telephone.svg" \
    --plugin gtk

# linuxdeploy's excludelist assumes these come with every desktop, but slimmer installs
# (minimal containers, some immutable distros) lack them; they are safe to bundle.
for lib in libharfbuzz.so.0 libharfbuzz-subset.so.0 libfribidi.so.0 libgraphite2.so.3; do
    src="$(ldconfig -p | awk -v l="$lib" '$1 == l && /x86-64/ { print $NF; exit }')"
    [ -n "$src" ] || continue
    cp -L "$src" "$APPDIR/usr/lib/$lib"
    patchelf --set-rpath '$ORIGIN' "$APPDIR/usr/lib/$lib"
done

# appimagetool wants a PNG .DirIcon (file managers show it as the AppImage's icon).
if command -v rsvg-convert >/dev/null 2>&1; then
    rsvg-convert -w 256 -h 256 Linux/Resources/com.tlphn.Telephone.svg -o "$APPDIR/com.tlphn.Telephone.png"
    ln -sf com.tlphn.Telephone.png "$APPDIR/.DirIcon"
fi

OUT="$DIST/Telephone-$VERSION-$ARCH.AppImage"
rm -f "$OUT"
ARCH=$ARCH VERSION=$VERSION "$TOOLS/appimagetool-x86_64.AppImage" --no-appstream "$APPDIR" "$OUT"
chmod +x "$OUT"
( cd "$DIST" && sha256sum "$(basename "$OUT")" "$TARNAME.tar.gz" > SHA256SUMS )
ls -lh "$DIST"
