Telephone is a VoIP SIP softphone for Mac. It allows you to make phone
calls over the Internet or your company network. If your phone line
supports SIP protocol, you can use it on your Mac instead of a
physical phone anywhere you have a decent network connection.

## Building

### Opus

Opus codec is optional.

Download:

    $ curl -O https://archive.mozilla.org/pub/opus/opus-1.3.1.tar.gz
    $ tar xzvf opus-1.3.1.tar.gz
    $ cd opus-1.3.1

Build and install:

    $ ./configure --prefix=/path/to/Telephone/ThirdParty/Opus --disable-shared CFLAGS='-arch arm64 -arch x86_64 -Os -mmacosx-version-min=15.6'
    $ make
    $ make install

### LibreSSL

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

### PJSIP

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

    
Build Telephone.

## Linux

Telephone also builds and runs as a GTK 4 app on Linux (amd64). The
Linux build uses Swift Package Manager (`Package.swift`) and shares the
`Domain` and `UseCases` layers with the Mac app; the Mac app is still
built with `Telephone.xcodeproj`.

Layout:

* `Linux/Sources/CTelephoneSIP` — a small C facade over pjsua (the
  Linux counterpart of `AKSIPUserAgent`, `AKSIPAccount` and `AKSIPCall`).
* `Linux/Sources/TelephoneLinuxCore` — the SIP adapter implementing the
  use case protocols (`UserAgent`, `Account`, `Call`,
  `KeyValueSettings`, `PropertyListStorage`, audio device factories) and
  the application model.
* `Linux/Sources/TelephoneLinux` — the GTK 4 user interface.

### Requirements

* A Swift 6 toolchain: <https://www.swift.org/install/linux/>
* On Debian/Ubuntu:

        $ sudo apt-get install build-essential pkg-config libgtk-4-dev \
            libasound2-dev libopus-dev libssl-dev uuid-dev

### Building

    $ scripts/linux/build.sh

This downloads and builds PJSIP 2.15.1 as static libraries into
`ThirdParty/PJSIP-Linux` (ALSA audio, which reaches PulseAudio and
PipeWire through their ALSA plugins; Opus is used when `libopus-dev`
is installed) and then builds `.build/release/telephone`.

Run the tests (Domain and UseCases tests, plus Linux adapter tests that
make a real loopback SIP call with the null sound device):

    $ scripts/linux/build.sh --test

Install the binary, desktop file and icon:

    $ scripts/linux/build.sh --install ~/.local

`scripts/linux/e2e-call-test.sh` runs an end-to-end call between two
instances registered with a local Kamailio under Xvfb (needs
`kamailio`, `xvfb`, `imagemagick` and `python3`).

### Running

    $ telephone [--port N] [--null-audio] [--config-dir DIR] [sip:URI]

Accounts are kept in `~/.config/telephone/accounts.json` (mode 0600;
the password is stored there in plain text, unlike the Keychain on
macOS), settings in `~/.config/telephone/settings.json`, and call
history and the PJSIP log in `~/.local/share/telephone`. See
`telephone --help` for the testing options.

## Contribution

For the legal reasons, pull requests are not accepted. Please feel
free to share your thoughts and ideas by commenting on the issues.
