#!/usr/bin/env bash
# End-to-end test of the tray icon (StatusNotifierItem) and running in the background. Starts a private D-Bus
# session, Xvfb with openbox, a test StatusNotifierWatcher/host (Linux/Tests/e2e/sni_watcher.py), and a local
# Asterisk, then checks that:
#
#   - Telephone registers a tray item with an icon and a menu (Show, status, Go Offline, Start at Login, Quit)
#   - closing the main window hides it; the process keeps running and stays registered
#   - an incoming call pops up the call window while the main window is hidden
#   - left-clicking the icon shows the window again
#   - Go Offline / Go Online unregisters and registers again
#   - Start at Login writes and removes an XDG autostart entry with --hidden
#   - Quit exits and unregisters
#   - --hidden starts without a window when there is a tray, and shows it when there is none
#   - without a tray, closing the window quits as before
#
#   scripts/linux/e2e-tray-test.sh [path/to/telephone] [screenshot-dir]
#
# Needs: asterisk (chan_pjsip), xvfb, openbox, wmctrl, xdotool, dbus (dbus-run-session), python3 with gi.
set -euo pipefail

if [ -z "${TELEPHONE_TRAY_TEST_IN_SESSION:-}" ]; then
    TELEPHONE_TRAY_TEST_IN_SESSION=1 exec dbus-run-session -- "$0" "$@"
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BIN="${1:-$(cd "$ROOT" && swift build -c release --show-bin-path)/telephone}"
SHOTS="${2:-}"
E2E="$ROOT/Linux/Tests/e2e"
WORK="$(mktemp -d)"
DISPLAY_NUMBER="${E2E_DISPLAY:-:95}"
ASTERISK="$(command -v asterisk || echo /usr/sbin/asterisk)"
PIDS=()
FAILED=0
PORT=15211

cleanup() {
    for pid in "${PIDS[@]}"; do kill "$pid" 2>/dev/null || true; done
    stop_phones 2>/dev/null || true
    "$ASTERISK" -C "$WORK/etc/asterisk.conf" -rx "core stop now" >/dev/null 2>&1 || true
    wait 2>/dev/null || true
    if [ "$FAILED" = 1 ]; then
        echo "--- watcher"; cat "$WORK/watcher.log" 2>/dev/null || true
        for f in "$WORK"/telephone-*.log; do echo "--- $f"; tail -n 30 "$f"; done
    fi
}
trap cleanup EXIT
fail() { echo "FAIL: $*"; FAILED=1; exit 1; }
pass() { echo "PASS: $*"; }
wait_for() { # seconds command...
    local seconds=$1; shift
    for _ in $(seq 1 $((seconds * 4))); do "$@" && return 0; sleep 0.25; done
    return 1
}

# --- Asterisk (registrar) -------------------------------------------------------------------------
MODULES=""
for d in /usr/lib/x86_64-linux-gnu/asterisk/modules /usr/lib64/asterisk/modules /usr/lib/asterisk/modules; do
    if [ -f "$d/chan_pjsip.so" ]; then MODULES="$d"; break; fi
done
[ -n "$MODULES" ] || { echo "chan_pjsip.so not found; install asterisk" >&2; exit 1; }
mkdir -p "$WORK/etc" "$WORK/lib" "$WORK/spool" "$WORK/run" "$WORK/log"
for f in "$E2E"/asterisk/*.conf; do
    sed -e "s|@WORK@|$WORK|g" -e "s|@MODULES@|$MODULES|g" "$f" > "$WORK/etc/$(basename "$f")"
done
"$ASTERISK" -C "$WORK/etc/asterisk.conf" -f -n -q > "$WORK/asterisk.out" 2>&1 & PIDS+=($!)
ast() { "$ASTERISK" -C "$WORK/etc/asterisk.conf" -rx "$1" 2>/dev/null; }
wait_for 60 sh -c "'$ASTERISK' -C '$WORK/etc/asterisk.conf' -rx 'pjsip show transports' 2>/dev/null | grep -q transport-udp" \
    || fail "Asterisk did not start"
registered() { ast "pjsip show contacts" | grep -q "Contact:  1001/sip:1001@127.0.0.1:$PORT"; }
unregistered() { ! registered; }

# --- Desktop -------------------------------------------------------------------------------------
Xvfb "$DISPLAY_NUMBER" -screen 0 1280x800x24 > "$WORK/xvfb.log" 2>&1 & PIDS+=($!)
sleep 1
export DISPLAY="$DISPLAY_NUMBER" GDK_BACKEND=x11 GTK_A11Y=none NO_AT_BRIDGE=1
openbox > "$WORK/openbox.log" 2>&1 & PIDS+=($!)
sleep 1
export TELEPHONE_AUTOSTART_DIR="$WORK/autostart"

start_watcher() {
    python3 "$E2E/sni_watcher.py" serve "$WORK/items" > "$WORK/watcher.log" 2>&1 & WATCHER=$!; PIDS+=($WATCHER)
    wait_for 10 grep -q "watcher ready" "$WORK/watcher.log" || fail "test tray host did not start"
}
mkdir -p "$WORK/cfg"
cat > "$WORK/cfg/accounts.json" <<JSON
[{"uuid":"TRAY-1001","isEnabled":true,"fullName":"Tray Test","sipAddress":"1001@127.0.0.1","registrar":"127.0.0.1:5062",
  "username":"","password":"secret","proxy":"","transport":"udp","reregistrationTime":300,"registers":true}]
JSON
RUN=0
start_phone() { # extra args...
    RUN=$((RUN + 1))
    "$BIN" --config-dir "$WORK/cfg" --null-audio --port $PORT "$@" > "$WORK/telephone-$RUN.log" 2>&1 & PHONE=$!; PIDS+=($PHONE)
}
# Match on the command line too: with an AppImage, $PHONE is the AppImage runtime and Telephone is its child.
alive() { kill -0 "$PHONE" 2>/dev/null || pgrep -f -- "--config-dir $WORK/cfg" >/dev/null; }
stop_phones() { pkill -TERM -f -- "--config-dir $WORK/cfg" 2>/dev/null || true; kill "$PHONE" 2>/dev/null || true; }
exited() { ! alive; }
item() { head -n 1 "$WORK/items"; }
has_item() { [ -s "$WORK/items" ]; }
main_window() { xdotool search --onlyvisible --name '^Telephone$' 2>/dev/null | head -n 1; }
main_visible() { [ -n "$(main_window)" ]; }
main_hidden() { ! main_visible; }
call_window_visible() { xdotool search --onlyvisible --name '^(Incoming Call|Call)$' >/dev/null 2>&1; }
close_main() { wmctrl -i -c "$(main_window)"; }
menu() { python3 "$E2E/sni_watcher.py" menu "$(item)"; }
click() { python3 "$E2E/sni_watcher.py" click "$(item)" "$1"; }
shot() { [ -z "$SHOTS" ] || { mkdir -p "$SHOTS"; import -window root "$SHOTS/$1.png" 2>/dev/null || true; }; }

# --- With a tray ---------------------------------------------------------------------------------
echo "== With a tray host"
start_watcher
start_phone
wait_for 20 registered || fail "Telephone did not register"
wait_for 10 has_item || fail "no tray item registered with the watcher"
wait_for 10 main_visible || fail "main window not shown at start"
python3 "$E2E/sni_watcher.py" props "$(item)" > "$WORK/props.json"
python3 - "$WORK/props.json" <<'PY' || fail "tray item properties"
import json, sys
p = json.load(open(sys.argv[1]))
assert p["Id"] == "com.tlphn.Telephone", p["Id"]
assert p["IconName"] == "com.tlphn.Telephone-tray", p["IconName"]
assert p["IconPixmap"] and all(w > 0 and n == w * h * 4 for w, h, n in p["IconPixmap"]), p["IconPixmap"]
assert p["Menu"] == "/MenuBar" and p["Status"] == "Active"
print("  item:", p["Id"], "icon sizes:", [w for w, _, _ in p["IconPixmap"]], "tooltip:", p["ToolTip"][2:])
PY
wait_for 10 sh -c "python3 '$E2E/sni_watcher.py' menu '$(item)' | grep -q 'Online'" || fail "menu doesn't show the registration status"
menu | python3 -c 'import json,sys; print("  menu:", [i["label"] for i in json.load(sys.stdin) if i["visible"]])'
pass "tray item with icon and menu"
shot tray-main-window

close_main
wait_for 5 main_hidden || fail "closing the main window didn't hide it"
sleep 3
alive || fail "process exited after closing the main window"
registered || fail "unregistered after closing the main window"
pass "closing the window hides it; still running and registered"

python3 "$E2E/sni_watcher.py" activate "$(item)"
wait_for 5 main_visible || fail "clicking the tray icon didn't show the window"
pass "clicking the tray icon shows the window"
close_main
wait_for 5 main_hidden || fail "closing the main window again didn't hide it"

python3 "$E2E/sip_uac.py" --target 127.0.0.1:$PORT --timeout 8 > "$WORK/uac.log" 2>&1 & UAC=$!
wait_for 6 call_window_visible || { cat "$WORK/uac.log"; fail "incoming call didn't show the call window while hidden"; }
shot tray-incoming-call
main_hidden || fail "the main window came back for an incoming call"
pass "incoming call pops up the call window while the main window is hidden"
wait "$UAC" 2>/dev/null || true
wait_for 10 sh -c "! xdotool search --onlyvisible --name '^(Incoming Call|Call)\$' >/dev/null 2>&1" || true

click "Go Offline"
wait_for 10 unregistered || fail "Go Offline didn't unregister"
wait_for 5 sh -c "python3 '$E2E/sni_watcher.py' menu '$(item)' | grep -q 'Go Online'" || fail "menu doesn't offer Go Online"
click "Go Online"
wait_for 10 registered || fail "Go Online didn't register again"
pass "Go Offline / Go Online"

click "Start at Login"
wait_for 5 test -f "$WORK/autostart/com.tlphn.Telephone.desktop" || fail "Start at Login didn't write the autostart entry"
grep -q -- '--hidden' "$WORK/autostart/com.tlphn.Telephone.desktop" || fail "autostart entry doesn't start hidden"
wait_for 5 sh -c "python3 '$E2E/sni_watcher.py' menu '$(item)' | grep -q '\"Start at Login\", \"enabled\": true, \"visible\": true, \"toggle-state\": 1'" \
    || fail "Start at Login isn't checked"
click "Start at Login"
wait_for 5 sh -c "! test -f '$WORK/autostart/com.tlphn.Telephone.desktop'" || fail "unchecking Start at Login didn't remove the entry"
pass "Start at Login adds and removes the autostart entry"

click "Quit"
wait_for 10 exited || fail "Quit didn't exit"
wait_for 10 unregistered || fail "Quit didn't unregister"
pass "Quit exits and unregisters"

start_phone --hidden
wait_for 20 registered || fail "--hidden: did not register"
wait_for 10 has_item || fail "--hidden: no tray item"
sleep 4
main_hidden || fail "--hidden showed the window although there is a tray"
pass "--hidden starts in the tray"
click "Show Telephone"
wait_for 5 main_visible || fail "Show Telephone didn't show the window"
pass "Show Telephone"
shot tray-show
stop_phones; wait_for 10 exited || fail "could not stop Telephone"

# --- Without a tray ------------------------------------------------------------------------------
echo "== Without a tray host"
kill "$WATCHER"; sleep 1
wait_for 10 unregistered || true
start_phone --hidden
wait_for 20 registered || fail "no tray: did not register"
wait_for 8 main_visible || fail "--hidden without a tray left no window"
pass "--hidden without a tray shows the window"
close_main
wait_for 10 exited || fail "without a tray, closing the window didn't quit"
pass "without a tray, closing the window quits"

echo "Tray test passed"
