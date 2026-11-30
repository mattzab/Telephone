#!/bin/sh
# Installs the tray icon (com.tlphn.Telephone-tray) into an icon theme directory, e.g. PREFIX/share/icons.
#   scripts/linux/install-tray-icons.sh DEST/share/icons
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DEST="$1"
install -Dm644 "$ROOT/Linux/Resources/com.tlphn.Telephone-tray.svg" "$DEST/hicolor/scalable/apps/com.tlphn.Telephone-tray.svg"
for s in 16 22 24 32 48 64; do
    install -Dm644 "$ROOT/Linux/Resources/tray-icons/com.tlphn.Telephone-tray-$s.png" \
        "$DEST/hicolor/${s}x${s}/apps/com.tlphn.Telephone-tray.png"
done
