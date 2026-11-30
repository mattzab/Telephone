# Telephone for Linux

A SIP softphone for Linux. Make phone calls over the Internet or your
company network: if your phone line or PBX speaks SIP, Telephone can
stand in for a physical phone anywhere you have a decent network
connection.

Install it for the current user (x86_64, no root needed):

    curl -fsSL https://raw.githubusercontent.com/mattzab/Telephone/master/scripts/install.sh | sh

This is a Linux port of [Telephone](https://github.com/64characters/Telephone)
by 64 Characters, the SIP softphone for Mac. It keeps the Mac app's
`Domain` and `UseCases` code and adds a GTK 4 interface and a PJSIP
adapter for Linux; the Mac app still builds from the same tree.

## Features

* SIP accounts over UDP, TCP or TLS, with registration and an optional
  outbound proxy
* Dial pad, `sip:` and `tel:` links, and a recent calls list
* Incoming call window with Answer and Decline, ringtone
* Mute, hold, and DTMF keypad during calls
* A call window that shrinks to a single Hang Up button
* Audio through ALSA, which also reaches PulseAudio and PipeWire;
  Opus, G.722, G.711 and other PJSIP codecs

## Install

### One-line install

    curl -fsSL https://raw.githubusercontent.com/mattzab/Telephone/master/scripts/install.sh | sh

The script downloads the newest release's AppImage from
[GitHub Releases](https://github.com/mattzab/Telephone/releases),
checks its SHA-256, and installs:

* `~/.local/bin/Telephone.AppImage` and a `~/.local/bin/telephone` launcher
* `~/.local/share/applications/com.tlphn.Telephone.desktop`, so Telephone
  is in your app menu and opens `sip:` and `tel:` links
* `~/.local/share/icons/hicolor/scalable/apps/com.tlphn.Telephone.svg`

Pin a version with `TELEPHONE_VERSION=v0.1.0-linux`, or remove it again with
`curl -fsSL .../scripts/install.sh | sh -s -- --uninstall`.

### AppImage

Download `Telephone-<version>-x86_64.AppImage` from the
[releases page](https://github.com/mattzab/Telephone/releases), then:

    chmod +x Telephone-*-x86_64.AppImage
    ./Telephone-*-x86_64.AppImage

The AppImage bundles the Swift runtime, PJSIP, GTK 4 and their libraries.
It needs:

* x86_64 Linux with glibc 2.38 or newer (Ubuntu 24.04, Debian 13,
  Fedora 39, or newer)
* ALSA (`libasound2`; on PulseAudio or PipeWire systems also their ALSA
  plugin, which desktop installs have), fontconfig, and an X11 or Wayland
  session (it runs through XWayland on Wayland)
* FUSE to mount itself (`libfuse2`/`fuse3`, standard on desktops). Without
  it, run it with `--appimage-extract-and-run` or set
  `APPIMAGE_EXTRACT_AND_RUN=1`; the installed `telephone` launcher does
  this for you.

### Tarball

`telephone-<version>-linux-x86_64.tar.gz` has a plain binary with the
Swift runtime and PJSIP linked in, plus the desktop file and icon. It uses
the system's GTK 4, Opus and OpenSSL:

    sudo apt install libgtk-4-1 libasound2t64 libopus0 libssl3t64
    tar xzf telephone-*-linux-x86_64.tar.gz
    cp -r telephone-*-linux-x86_64/bin telephone-*-linux-x86_64/share ~/.local/

## Run

    telephone

or pick Telephone from your app menu. Click **Account** to add your SIP
account (SIP address, password, and optionally user name, registrar,
proxy and transport), and **Audio** to pick a microphone and speaker. Type
a number or SIP address and press **Call**, or click a recent call.

Drag the call window small and it turns into just a Hang Up button, with
the caller and call time in its title bar.

### Tray icon and running in the background

When your desktop has a system tray, Telephone adds an icon to it:

![Tray menu](docs/linux/tray-menu.png)

* Closing the main window hides it. Telephone keeps running and stays
  registered, so incoming calls still ring and open the call window.
* Left-click the icon to show or hide the window.
* The menu has **Show Telephone**, your registration status, **Go
  Offline / Go Online**, **Start at Login**, and **Quit**. Quit unregisters
  and exits.
* **Start at Login** adds `~/.config/autostart/com.tlphn.Telephone.desktop`,
  which starts Telephone in the tray (`telephone --hidden`). Uncheck it to
  remove the entry.

If there's no tray, closing the window quits Telephone as before, so you
aren't left with an invisible process. `--hidden` also shows the window
when no tray turns up within a few seconds.

The icon is a StatusNotifierItem (the freedesktop/KDE tray protocol, with a
D-Bus menu). Desktop support:

| Desktop | Tray |
| --- | --- |
| KDE Plasma 5/6, XFCE 4.16+, Cinnamon, MATE, Budgie, LXQt | Built in |
| Ubuntu (GNOME with the Ubuntu AppIndicators extension, on by default) | Built in |
| Plain GNOME (Fedora, Debian, Arch, ...) | Install and enable the [AppIndicator and KStatusNotifierItem Support](https://extensions.gnome.org/extension/615/appindicator-support/) extension (`gnome-shell-extension-appindicator` in most distros), then log out and back in |
| i3, sway and other tiling WMs | Works with a bar that hosts StatusNotifierItems (waybar, i3bar via snixembed, ...) |

Tested so far: XFCE 4.20's panel (icon, menu, left-click, hiding on close
and Quit, all checked by hand), and an automated test against a minimal
StatusNotifierWatcher (`scripts/linux/e2e-tray-test.sh`, run in CI). The
other desktops implement the same protocol but haven't been tried yet.
Reports are welcome.

Command line:

    telephone [options] [sip:URI | tel:NUMBER]

      --port N           Local SIP port (default 5060, or the next free port)
      --null-audio       Do not use sound hardware (testing, headless)
      --config-dir DIR   Keep accounts, settings and history in DIR
      --call URI         Place a call after starting
      --verbose          Also print the PJSIP log, with SIP messages, to the console
      --log-level N      PJSIP log file detail, 1-6 (default 4: includes SIP messages)
      --hidden           Start in the tray without showing the window
      --no-tray          Don't add a tray icon; closing the window quits
      --version          Print the version

See `telephone --help` for the rest of the testing options.

Where things are kept:

* `~/.config/telephone/accounts.json`: accounts (mode 0600; the password
  is stored there in plain text)
* `~/.config/telephone/settings.json`: settings such as audio devices
* `~/.local/share/telephone/`: call history and the PJSIP log

## Troubleshooting calls

Telephone writes a PJSIP log, including every SIP message it sends and
receives, to `~/.local/share/telephone/telephone.log`. The log from the
previous run is kept as `telephone.log.1`. To watch it live, quit Telephone
and start it from a terminal:

    telephone --verbose 2>&1 | tee ~/telephone-debug.log

Add `--log-level 5` for more detail. If Telephone can't answer a call (for
example, when the PBX insists on SRTP), the call window shows the reason,
and the reason is also written to the log.

On an Asterisk server with chan_pjsip, the matching view is:

    asterisk -rx "pjsip set logger on"     # then reproduce, and read the Asterisk console or full log
    asterisk -rx "pjsip show endpoint 1001"
    asterisk -rx "pjsip show contacts"

On older Asterisk/FreePBX extensions that use chan_sip (`pjsip` commands
don't exist), use `sip set debug peer 6330`, `sip show peer 6330` and
`sip show peers` instead.

Behind a home router (NAT), Telephone advertises the public address the
PBX saw it register from in its call SDP. Without that, a PBX that doesn't
do symmetric RTP (chan_sip `nat=no`) would send your audio to a private LAN
address. If you use a STUN server, it takes precedence.

Check that the extension has exactly one contact, meaning Telephone isn't
running twice. Also check that the endpoint doesn't require encryption:
`media_encryption` set to anything other than `no`, or `webrtc=yes`,
needs SRTP, and Telephone only uses SRTP on TLS accounts.

## Build from source

You need a Swift 6 toolchain (<https://www.swift.org/install/linux/>)
and, on Debian or Ubuntu:

    sudo apt-get install build-essential pkg-config libgtk-4-dev \
        libasound2-dev libopus-dev libssl-dev uuid-dev

Then:

    git clone https://github.com/mattzab/Telephone.git
    cd Telephone
    scripts/linux/build.sh                    # builds .build/release/telephone
    scripts/linux/build.sh --test             # ...and runs the tests
    scripts/linux/build.sh --install ~/.local # ...and installs it with the desktop file and icon

`build.sh` first downloads and builds PJSIP 2.15.1 as static libraries
into `ThirdParty/PJSIP-Linux` (ALSA audio; Opus when `libopus-dev` is
installed).

Other scripts:

* `scripts/linux/package.sh VERSION` builds the AppImage and tarball into
  `dist/` (the release workflow runs it on Ubuntu 24.04).
* `scripts/linux/e2e-call-test.sh` makes a call between two instances
  registered with a local Kamailio under Xvfb (needs `kamailio`, `xvfb`,
  `imagemagick` and `python3`).
* `scripts/linux/e2e-asterisk-test.sh` registers three instances with a
  local Asterisk and tests click-to-call dialing. It covers AMI Originate
  to an agent phone, which then has to ring the customer; auto-answer
  headers; legacy `chan_sip`; and the INVITE shapes PBXs send (needs
  `asterisk`, `xvfb` and `python3`).
* `scripts/linux/e2e-tray-test.sh` tests the tray icon and running in the
  background against a test tray host (needs `asterisk`, `xvfb`, `openbox`,
  `wmctrl`, `xdotool`, `dbus` and `python3-gi`).

### Layout

* `Domain`, `UseCases`: shared with the Mac app, built by SwiftPM
  (`Package.swift`) on Linux and by Xcode on macOS
* `Linux/Sources/CTelephoneSIP`: a small C facade over pjsua (the Linux
  counterpart of the Mac app's `AKSIPUserAgent`, `AKSIPAccount` and
  `AKSIPCall`)
* `Linux/Sources/TelephoneLinuxCore`: the SIP adapter that implements
  the use case protocols, plus the application model
* `Linux/Sources/TelephoneLinux`: the GTK 4 interface
* `Telephone`, `Telephone.xcodeproj`: the original Mac app

### Building the Mac app

The macOS app still builds with Xcode from `Telephone.xcodeproj`. It
needs Opus, LibreSSL and PJSIP built into `ThirdParty`:

#### Opus

Opus codec is optional.

Download:

    $ curl -O https://archive.mozilla.org/pub/opus/opus-1.3.1.tar.gz
    $ tar xzvf opus-1.3.1.tar.gz
    $ cd opus-1.3.1

Build and install:

    $ ./configure --prefix=/path/to/Telephone/ThirdParty/Opus --disable-shared CFLAGS='-arch arm64 -arch x86_64 -Os -mmacosx-version-min=15.6'
    $ make
    $ make install

#### LibreSSL

Download:

    $ curl -O https://ftp.openbsd.org/pub/OpenBSD/LibreSSL/libressl-3.1.5.tar.gz
    $ curl -O https://ftp.openbsd.org/pub/OpenBSD/LibreSSL/libressl-3.1.5.tar.gz.asc
    $ gpg --verify libressl-3.1.5.tar.gz.asc
    $ tar xzvf libressl-3.1.5.tar.gz
    $ cd libressl-3.1.5

Build and install:

    $ ./configure --prefix=/path/to/Telephone/ThirdParty/LibreSSL --disable-shared CFLAGS='-arch arm64 -arch x86_64 -Os -mmacosx-version-min=15.6'
    $ make
    $ make install

#### PJSIP

Download:

    $ curl -o pjproject-2.10.tar.gz https://codeload.github.com/pjsip/pjproject/tar.gz/2.10
    $ tar xzvf pjproject-2.10.tar.gz
    $ cd pjproject-2.10

Create `pjlib/include/pj/config_site.h`:

    #define PJSIP_DONT_SWITCH_TO_TCP 1
    #define PJSUA_MAX_ACC 32
    #define PJMEDIA_RTP_PT_TELEPHONE_EVENTS 101
    #define PJ_DNS_MAX_IP_IN_A_REC 32
    #define PJ_DNS_SRV_MAX_ADDR 32
    #define PJSIP_MAX_RESOLVED_ADDRESSES 32
    #define PJ_HAS_IPV6 1

Patch:

    $ patch -p0 -i /path/to/Telephone/ThirdParty/PJSIP/patches/sock_qos_darwin.patch
    $ patch -p0 -i /path/to/Telephone/ThirdParty/PJSIP/patches/os_core_unix.patch
    $ patch -p0 -i /path/to/Telephone/ThirdParty/PJSIP/patches/coreaudio_dev.patch

Build and install (remove `--with-opus` option if you don’t need Opus):

    $ ./configure --prefix=/path/to/Telephone/ThirdParty/PJSIP --with-opus=/path/to/Telephone/ThirdParty/Opus --with-ssl=/path/to/Telephone/ThirdParty/LibreSSL --disable-video --disable-libyuv --disable-libwebrtc --host=arm-apple-darwin CFLAGS='-arch arm64 -arch x86_64 -Os -DNDEBUG -mmacosx-version-min=15.6' CXXFLAGS='-arch arm64 -arch x86_64 -Os -DNDEBUG -mmacosx-version-min=15.6'
    $ make lib
    $ make install


Then open `Telephone.xcodeproj` and build the Telephone scheme.

## Credits and license

Telephone was created by Alexey Kuznetsov and is developed by
[64 Characters](https://www.64characters.com/) as a SIP softphone for
Mac: <https://github.com/64characters/Telephone>. This Linux port is
built on their work.

Copyright © 2008-2016 Alexey Kuznetsov, © 2016-2022 64 Characters, and
the Linux port's contributors. Telephone is free software, released
under the GNU General Public License version 3 or later; see
[LICENSE](LICENSE).

PJSIP is © Teluu Inc. and licensed under the GPL version 2 or later.

The upstream project doesn't accept pull requests; please report issues
with the Linux port in this repository, not upstream.
