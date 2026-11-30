#!/usr/bin/env bash
# Click-to-call end-to-end test against Asterisk (chan_pjsip). Three Telephone instances register as agent
# phones 1001 and 1003 and customer 1002, then:
#
#   1. AMI Originate PJSIP/1001 -> 1002: the agent phone rings, answers, and Asterisk must go on to ring
#      the customer and bring that leg up (the Zendesk-dialer pattern).
#   2. The same through a Local channel to 1003, whose endpoint uses 100rel=required, session timers,
#      ICE, rtcp-mux, optimistic SDES-SRTP, Opus/G.722 first, and gets Call-Info/Alert-Info auto-answer
#      headers.
#   3. AMI Originate over legacy chan_sip (peer 6330 set up like a FreePBX SIP extension with nat=no).
#   4. INVITEs in the shapes PBXs send straight to the agent phone: late offer (no SDP), ulaw-only with
#      ptime, audio+video, many codecs, an UPDATE while ringing, and auto-answer headers.
#
# It also checks that the PJSIP log (with SIP messages) is written while Telephone runs.
#
#   scripts/linux/e2e-asterisk-test.sh [path/to/telephone]
#
# Needs: asterisk (with chan_pjsip and chan_sip), xvfb (Xvfb), python3.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BIN="${1:-$(cd "$ROOT" && swift build -c release --show-bin-path)/telephone}"
E2E="$ROOT/Linux/Tests/e2e"
WORK="$(mktemp -d)"
DISPLAY_NUMBER="${E2E_DISPLAY:-:96}"
ASTERISK="$(command -v asterisk || echo /usr/sbin/asterisk)"
PIDS=()
FAILED=0

cleanup() {
    for pid in "${PIDS[@]}"; do kill "$pid" 2>/dev/null || true; done
    "$ASTERISK" -C "$WORK/etc/asterisk.conf" -rx "core stop now" >/dev/null 2>&1 || true
    wait 2>/dev/null || true
    if [ "$FAILED" = 1 ]; then
        echo "--- Asterisk log"; tail -n 60 "$WORK/log/messages" 2>/dev/null || true
        for phone in 1001 1002 1003 6330 6331; do
            echo "--- Telephone $phone"; tail -n 20 "$WORK/$phone.log" 2>/dev/null || true
            echo "--- Telephone $phone PJSIP log (last SIP messages)"; tail -n 80 "$WORK/$phone/data/telephone.log" 2>/dev/null || true
        done
    fi
}
trap cleanup EXIT

# --- Asterisk ----------------------------------------------------------------------------------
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
for _ in $(seq 1 60); do
    "$ASTERISK" -C "$WORK/etc/asterisk.conf" -rx "pjsip show transports" 2>/dev/null | grep -q transport-udp && break
    sleep 1
done
"$ASTERISK" -C "$WORK/etc/asterisk.conf" -rx "pjsip show transports" | grep -q transport-udp \
    || { FAILED=1; echo "Asterisk did not start" >&2; cat "$WORK/asterisk.out"; exit 1; }
ast() { "$ASTERISK" -C "$WORK/etc/asterisk.conf" -rx "$1"; }

# --- Phones ------------------------------------------------------------------------------------
Xvfb "$DISPLAY_NUMBER" -screen 0 1280x800x24 > "$WORK/xvfb.log" 2>&1 & PIDS+=($!)
sleep 1
export DISPLAY="$DISPLAY_NUMBER" GDK_BACKEND=x11 GTK_A11Y=none NO_AT_BRIDGE=1

phone() { # extension port [registrar]
    mkdir -p "$WORK/$1"
    cat > "$WORK/$1/accounts.json" <<JSON
[{"uuid":"PHONE-$1","isEnabled":true,"fullName":"Phone $1","sipAddress":"$1@127.0.0.1","registrar":"${3:-127.0.0.1:5062}",
  "username":"","password":"secret","proxy":"","transport":"udp","reregistrationTime":300,"registers":true}]
JSON
    "$BIN" --config-dir "$WORK/$1" --null-audio --port "$2" --auto-answer > "$WORK/$1.log" 2>&1 & PIDS+=($!)
}
phone 1001 15201
phone 1002 15202
phone 1003 15203
phone 6330 15204 127.0.0.1:5063
phone 6331 15205 127.0.0.1:5063

for _ in $(seq 1 30); do
    [ "$(ast "pjsip show contacts" | grep -c 'Contact:  100[123]/')" = 3 ] && break
    sleep 1
done
ast "pjsip show contacts" | grep 'Contact:  100' || true
[ "$(ast "pjsip show contacts" | grep -c 'Contact:  100[123]/')" = 3 ] \
    || { FAILED=1; echo "FAIL: not all phones registered with Asterisk" >&2; exit 1; }

for _ in $(seq 1 30); do
    [ "$(ast "sip show peers" | grep -c '^633[01]/.* OK ')" = 2 ] && break
    sleep 1
done
ast "sip show peers" | grep '^633' || true
[ "$(ast "sip show peers" | grep -c '^633[01]/.* OK ')" = 2 ] \
    || { FAILED=1; echo "FAIL: not all phones registered with chan_sip" >&2; exit 1; }

run() { # description command...
    echo "== $1"; shift
    if ! "$@"; then FAILED=1; fi
    sleep 1
}

run "Click-to-call: originate to agent 1001, then dial customer 1002" \
    python3 "$E2E/ami_originate.py" --channel PJSIP/1001 --exten 1002 --customer PJSIP/1002
run "Click-to-call through a Local channel to agent 1003 (picky PBX, auto-answer headers)" \
    python3 "$E2E/ami_originate.py" --channel Local/1003@agents --exten 1002 --customer PJSIP/1002

run "Click-to-call over legacy chan_sip: originate SIP/6330 (nat=no, defaultuser 6321), then dial SIP/6331" \
    python3 "$E2E/ami_originate.py" --channel SIP/6330 --exten 6331 --customer SIP/6331

for shape in "--sdp offer" "--sdp none" "--sdp ulaw-ptime" "--sdp video" "--sdp many" "--early-update"; do
    # shellcheck disable=SC2086
    run "INVITE straight to the agent phone: $shape" python3 "$E2E/sip_uac.py" --target 127.0.0.1:15201 $shape
done
run "INVITE with auto-answer headers" python3 "$E2E/sip_uac.py" --target 127.0.0.1:15201 \
    --header "Call-Info: <sip:127.0.0.1>;answer-after=0" \
    --header "Alert-Info: <http://127.0.0.1>;info=alert-autoanswer;answer-after=0"

echo "== PJSIP log is written while Telephone runs"
if grep -q "INVITE sip:1001@" "$WORK/1001/data/telephone.log"; then
    echo "PASS ($(wc -l < "$WORK/1001/data/telephone.log") lines, SIP messages included)"
else
    echo "FAIL: no SIP messages in $WORK/1001/data/telephone.log"; FAILED=1
fi

if [ "$FAILED" = 1 ]; then
    echo "Asterisk click-to-call test FAILED"
    exit 1
fi
echo "Asterisk click-to-call test passed"
