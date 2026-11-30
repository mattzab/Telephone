#!/usr/bin/env bash
# End-to-end GUI call test: starts a local Kamailio registrar (digest auth), two
# Telephone instances under Xvfb that register as alice and bob, has alice call
# bob, bob answer automatically, alice hang up after a few seconds, and then
# checks both call histories. Optionally saves a screenshot of the connected call.
#
#   scripts/linux/e2e-call-test.sh [path/to/telephone] [screenshot.png]
#
# Needs: kamailio, xvfb (Xvfb), imagemagick (import, for the screenshot), python3.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BIN="${1:-$(cd "$ROOT" && swift build -c release --show-bin-path)/telephone}"
SHOT="${2:-}"
WORK="$(mktemp -d)"
DISPLAY_NUMBER="${E2E_DISPLAY:-:97}"
KAMAILIO="$(command -v kamailio || echo /usr/sbin/kamailio)"
PIDS=()

cleanup() {
    for pid in "${PIDS[@]}"; do kill "$pid" 2>/dev/null || true; done
    [ -f "$WORK/kamailio.pid" ] && kill "$(cat "$WORK/kamailio.pid")" 2>/dev/null || true
    wait 2>/dev/null || true
}
trap cleanup EXIT

account() { # uuid user
    cat > "$WORK/$2/accounts.json" <<JSON
[{"uuid":"$1","isEnabled":true,"fullName":"${2^}","sipAddress":"$2@telephone.test","registrar":"127.0.0.1:5080",
  "username":"","password":"secret","proxy":"","transport":"udp","reregistrationTime":300,"registers":true}]
JSON
}

mkdir -p "$WORK/alice" "$WORK/bob"
account ALICE alice
account BOB bob

"$KAMAILIO" -f "$ROOT/Linux/Tests/e2e/kamailio.cfg" -P "$WORK/kamailio.pid" -E > "$WORK/kamailio.log" 2>&1
Xvfb "$DISPLAY_NUMBER" -screen 0 1280x800x24 > "$WORK/xvfb.log" 2>&1 & PIDS+=($!)
sleep 1
export DISPLAY="$DISPLAY_NUMBER" GDK_BACKEND=x11 GTK_A11Y=none NO_AT_BRIDGE=1

"$BIN" --config-dir "$WORK/bob" --null-audio --port 15172 --auto-answer > "$WORK/bob.log" 2>&1 & PIDS+=($!)
sleep 2
"$BIN" --config-dir "$WORK/alice" --null-audio --port 15170 --call bob --hang-up-after 4 > "$WORK/alice.log" 2>&1 & PIDS+=($!)

if [ -n "$SHOT" ]; then
    sleep 5
    import -window root "$SHOT" && echo "Screenshot saved to $SHOT"
fi

for _ in $(seq 1 30); do
    if [ -f "$WORK/alice/data/CallHistories/ALICE.plist" ] && [ -f "$WORK/bob/data/CallHistories/BOB.plist" ]; then
        break
    fi
    sleep 1
done

python3 - "$WORK" <<'PY'
import plistlib, sys
work = sys.argv[1]
def records(user, uuid):
    with open(f"{work}/{user}/data/CallHistories/{uuid}.plist", "rb") as f:
        return plistlib.load(f)
alice, bob = records("alice", "ALICE"), records("bob", "BOB")
print("alice:", alice)
print("bob:", bob)
assert len(alice) == 1 and not alice[0]["incoming"] and alice[0]["user"] == "bob", "alice made one call to bob"
assert len(bob) == 1 and bob[0]["incoming"] and not bob[0]["missed"] and bob[0]["user"] == "alice", "bob answered alice"
assert alice[0]["duration"] >= 3, "call lasted until alice hung up"
print("E2E call test passed")
PY
grep -c "REGISTER" "$WORK/kamailio.log" | xargs echo "Registrations seen by Kamailio:"
