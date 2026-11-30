#!/usr/bin/env bash
# Builds PJSIP (pjproject) as static, position-independent libraries for
# Linux and installs it into ThirdParty/PJSIP-Linux. Uses system Opus and
# OpenSSL (install libopus-dev and libssl-dev first) and ALSA for audio
# (PulseAudio/PipeWire are reached through their ALSA plugins).
set -euo pipefail

PJSIP_VERSION="${PJSIP_VERSION:-2.15.1}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PREFIX="${PJSIP_PREFIX:-$ROOT/ThirdParty/PJSIP-Linux}"
WORK="${PJSIP_WORK_DIR:-$ROOT/.build-thirdparty}"
JOBS="${JOBS:-$(nproc)}"

if [ -f "$PREFIX/lib/pkgconfig/libpjproject.pc" ] && [ "${FORCE:-0}" != "1" ]; then
    echo "PJSIP already installed in $PREFIX (set FORCE=1 to rebuild)"
    exit 0
fi

mkdir -p "$WORK"
cd "$WORK"
if [ ! -d "pjproject-$PJSIP_VERSION" ]; then
    curl -sSfL -o "pjproject-$PJSIP_VERSION.tar.gz" \
        "https://github.com/pjsip/pjproject/archive/refs/tags/$PJSIP_VERSION.tar.gz"
    tar xzf "pjproject-$PJSIP_VERSION.tar.gz"
fi
cd "pjproject-$PJSIP_VERSION"

cat > pjlib/include/pj/config_site.h <<'CONFIG'
#define PJSIP_DONT_SWITCH_TO_TCP 1
#define PJSUA_MAX_ACC 32
#define PJMEDIA_RTP_PT_TELEPHONE_EVENTS 101
#define PJ_DNS_MAX_IP_IN_A_REC 32
#define PJ_DNS_SRV_MAX_ADDR 32
#define PJSIP_MAX_RESOLVED_ADDRESSES 32
#define PJ_HAS_IPV6 1
#define PJMEDIA_HAS_VIDEO 0
#define PJMEDIA_AUDIO_DEV_HAS_ALSA 1
CONFIG

OPUS_ARG=""
if ! pkg-config --exists opus; then OPUS_ARG="--disable-opus"; fi

./configure --prefix="$PREFIX" \
    $OPUS_ARG \
    --disable-pjsua2 \
    --disable-video --disable-libyuv --disable-libwebrtc --disable-sdl \
    --disable-ffmpeg --disable-v4l2 --disable-openh264 --disable-vpx \
    --disable-bcg729 --disable-upnp \
    --disable-shared --enable-static \
    CFLAGS="-O2 -fPIC -DNDEBUG" CXXFLAGS="-O2 -fPIC -DNDEBUG"
make dep >/dev/null
make -j"$JOBS" lib
make install

# The libraries are static, so fold Libs.private into Libs: SwiftPM queries
# pkg-config without --static.
PC="$PREFIX/lib/pkgconfig/libpjproject.pc"
PRIVATE="$(sed -n 's/^Libs.private: *//p' "$PC")"
sed -i -e "/^Libs.private:/d" -e "s|^Libs: \(.*\)$|Libs: \1 $PRIVATE|" "$PC"
echo "PJSIP installed in $PREFIX"
