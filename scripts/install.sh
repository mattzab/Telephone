#!/bin/sh
# Installs the latest Telephone for Linux release for the current user.
#
#   curl -fsSL https://raw.githubusercontent.com/mattzab/Telephone/master/scripts/install.sh | sh
#
# Puts the AppImage in ~/.local/bin (with a `telephone` launcher next to it), and the
# .desktop file and icon under ~/.local/share so Telephone shows up in the app menu and
# handles sip: and tel: links. Nothing outside your home directory is touched.
#
# Environment:
#   TELEPHONE_VERSION=v0.1.0-linux   install this tag instead of the newest release
#   TELEPHONE_REPO=owner/repo        install from another fork (default mattzab/Telephone)
#   PREFIX=$HOME/.local              install somewhere else
#
# Uninstall:  curl -fsSL .../scripts/install.sh | sh -s -- --uninstall
set -eu

REPO="${TELEPHONE_REPO:-mattzab/Telephone}"
PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"
APP_ID=com.tlphn.Telephone
APPIMAGE="$BIN_DIR/Telephone.AppImage"
LAUNCHER="$BIN_DIR/telephone"
DESKTOP_FILE="$PREFIX/share/applications/$APP_ID.desktop"
ICON_FILE="$PREFIX/share/icons/hicolor/scalable/apps/$APP_ID.svg"
TRAY_ICON_FILE="$PREFIX/share/icons/hicolor/scalable/apps/$APP_ID-tray.svg"
AUTOSTART_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/$APP_ID.desktop"

say() { printf '%s\n' "$*"; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }

refresh_menus() {
    command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q "$PREFIX/share/applications" 2>/dev/null || true
    command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q -t "$PREFIX/share/icons/hicolor" 2>/dev/null || true
}

case "${1:-}" in
    -h|--help) sed -n '2,17p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//' || true; exit 0 ;;
    ""|--uninstall) ;;
    *) die "unknown option $1 (use --uninstall or --help)" ;;
esac

if [ "${1:-}" = "--uninstall" ]; then
    rm -f "$APPIMAGE" "$LAUNCHER" "$DESKTOP_FILE" "$ICON_FILE" "$TRAY_ICON_FILE" "$AUTOSTART_FILE"
    refresh_menus
    say "Removed Telephone. Your accounts and call history are still in ~/.config/telephone and ~/.local/share/telephone."
    exit 0
fi

[ "$(uname -s)" = Linux ] || die "this installer is for Linux"
case "$(uname -m)" in x86_64|amd64) ;; *) die "only x86_64 (amd64) builds are published so far; build from source for $(uname -m)" ;; esac

if command -v curl >/dev/null 2>&1; then
    fetch() { curl -fsSL --retry 3 -o "$2" "$1"; }
    fetch_stdout() { curl -fsSL --retry 3 -H 'Accept: application/vnd.github+json' "$1"; }
elif command -v wget >/dev/null 2>&1; then
    fetch() { wget -q -O "$2" "$1"; }
    fetch_stdout() { wget -q -O - --header='Accept: application/vnd.github+json' "$1"; }
else
    die "needs curl or wget"
fi

API="https://api.github.com/repos/$REPO/releases"
DOWNLOADS="https://github.com/$REPO/releases/download"
appimage_url() { printf '%s/%s/Telephone-%s-x86_64.AppImage' "$DOWNLOADS" "$1" "${1#v}"; }
exists() { if command -v curl >/dev/null 2>&1; then curl -fsIL -o /dev/null "$1"; else wget -q --spider "$1"; fi; }

URL=""
if [ -n "${TELEPHONE_VERSION:-}" ]; then
    URL="$(appimage_url "$TELEPHONE_VERSION")"
    exists "$URL" || die "no AppImage in a release tagged $TELEPHONE_VERSION of $REPO"
else
    # The newest release with an AppImage, pre-releases included (/releases/latest skips
    # them). Ask the API first; if it refuses (rate limit), walk the releases feed instead.
    if RELEASE_JSON="$(fetch_stdout "$API?per_page=20" 2>/dev/null)"; then
        URL="$(printf '%s' "$RELEASE_JSON" | grep -o '"browser_download_url": *"[^"]*x86_64\.AppImage"' | head -n 1 | sed 's/.*"\(https[^"]*\)"/\1/')"
    fi
    if [ -z "$URL" ]; then
        FEED="$(fetch_stdout "https://github.com/$REPO/releases.atom")" || die "could not list releases of $REPO"
        for tag in $(printf '%s' "$FEED" | grep -o 'releases/tag/[^"<]*' | sed 's|releases/tag/||' | head -n 10); do
            if exists "$(appimage_url "$tag")"; then URL="$(appimage_url "$tag")"; break; fi
        done
    fi
    [ -n "$URL" ] || die "no x86_64 AppImage found in the releases of $REPO"
fi
TAG="$(printf '%s' "$URL" | sed 's|.*/releases/download/\([^/]*\)/.*|\1|')"
SUMS_URL="$DOWNLOADS/$TAG/SHA256SUMS"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM
say "Downloading Telephone $TAG ..."
fetch "$URL" "$TMP/Telephone.AppImage"
if fetch "$SUMS_URL" "$TMP/SHA256SUMS" 2>/dev/null && command -v sha256sum >/dev/null 2>&1; then
    expected="$(grep "$(basename "$URL")\$" "$TMP/SHA256SUMS" | cut -d' ' -f1)"
    actual="$(sha256sum "$TMP/Telephone.AppImage" | cut -d' ' -f1)"
    [ -z "$expected" ] || [ "$expected" = "$actual" ] || die "checksum mismatch for $(basename "$URL")"
    [ -z "$expected" ] || say "Checksum OK"
fi
RAW="https://raw.githubusercontent.com/$REPO/$TAG/Linux/Resources"
fetch "$RAW/$APP_ID.svg" "$TMP/icon.svg"
fetch "$RAW/$APP_ID.desktop" "$TMP/app.desktop"
fetch "$RAW/$APP_ID-tray.svg" "$TMP/tray.svg" 2>/dev/null || true

mkdir -p "$BIN_DIR" "$(dirname "$DESKTOP_FILE")" "$(dirname "$ICON_FILE")"
install -m 755 "$TMP/Telephone.AppImage" "$APPIMAGE"

# The launcher falls back to extracting the AppImage when FUSE isn't available
# (containers, some minimal installs), so it starts either way.
cat > "$LAUNCHER" <<LAUNCH
#!/bin/sh
if ! command -v fusermount3 >/dev/null 2>&1 && ! command -v fusermount >/dev/null 2>&1; then
    export APPIMAGE_EXTRACT_AND_RUN=1
fi
exec "$APPIMAGE" "\$@"
LAUNCH
chmod 755 "$LAUNCHER"

# Desktop sessions often don't have ~/.local/bin on PATH, so point the menu entry at it directly.
sed "s|^Exec=telephone|Exec=$LAUNCHER|" "$TMP/app.desktop" > "$DESKTOP_FILE"
install -m 644 "$TMP/icon.svg" "$ICON_FILE"
[ ! -s "$TMP/tray.svg" ] || install -m 644 "$TMP/tray.svg" "$TRAY_ICON_FILE"
refresh_menus

say "Installed Telephone $TAG:"
say "  $APPIMAGE"
say "  $LAUNCHER"
say "  $DESKTOP_FILE"
case ":$PATH:" in *":$BIN_DIR:"*) ;; *) say "Note: $BIN_DIR is not on your PATH; start it from the app menu or run $LAUNCHER." ;; esac
command -v aplay >/dev/null 2>&1 || [ -e /usr/lib/x86_64-linux-gnu/libasound.so.2 ] || [ -e /usr/lib64/libasound.so.2 ] || \
    say "Note: Telephone needs ALSA (libasound2) for sound; install it with your package manager."
say "Run: telephone"
