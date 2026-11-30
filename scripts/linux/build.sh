#!/usr/bin/env bash
# Builds Telephone for Linux.
#
#   scripts/linux/build.sh                 # release build of .build/release/telephone
#   scripts/linux/build.sh --debug         # debug build
#   scripts/linux/build.sh --test          # build and run all tests
#   scripts/linux/build.sh --install DIR   # build and install into DIR (e.g. ~/.local or /usr/local)
#
# Needs a Swift 6 toolchain (https://www.swift.org/install/linux/) and, on Debian/Ubuntu:
#   sudo apt-get install build-essential pkg-config libgtk-4-dev libasound2-dev \
#       libopus-dev libssl-dev uuid-dev
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

CONFIGURATION=release
RUN_TESTS=0
INSTALL_PREFIX=""
while [ $# -gt 0 ]; do
    case "$1" in
        --debug) CONFIGURATION=debug ;;
        --test) RUN_TESTS=1 ;;
        --install) INSTALL_PREFIX="${2:?--install needs a directory}"; shift ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "Unknown option $1" >&2; exit 2 ;;
    esac
    shift
done

command -v swift >/dev/null || { echo "swift not found; install a Swift 6 toolchain" >&2; exit 1; }
for pkg in gtk4 alsa openssl; do
    pkg-config --exists "$pkg" || { echo "Missing development package for $pkg" >&2; exit 1; }
done

"$ROOT/scripts/linux/build-pjsip.sh"
export PKG_CONFIG_PATH="$ROOT/ThirdParty/PJSIP-Linux/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

swift build -c "$CONFIGURATION" --product telephone
BIN="$(swift build -c "$CONFIGURATION" --show-bin-path)/telephone"
echo "Built $BIN"

if [ "$RUN_TESTS" = 1 ]; then
    swift test
fi

if [ -n "$INSTALL_PREFIX" ]; then
    install -Dm755 "$BIN" "$INSTALL_PREFIX/bin/telephone"
    install -Dm644 Linux/Resources/com.tlphn.Telephone.desktop \
        "$INSTALL_PREFIX/share/applications/com.tlphn.Telephone.desktop"
    install -Dm644 Linux/Resources/com.tlphn.Telephone.svg \
        "$INSTALL_PREFIX/share/icons/hicolor/scalable/apps/com.tlphn.Telephone.svg"
    scripts/linux/install-tray-icons.sh "$INSTALL_PREFIX/share/icons"
    echo "Installed into $INSTALL_PREFIX"
fi
