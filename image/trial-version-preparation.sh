#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Called by disk.sh via EXTRA_SCRIPT: adds a local package archive to the test disk
set -euo pipefail
T=$1 A=$2/@cache/test P=$(mktemp -d)
v() { chroot "$T" /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 "$@"; }
[ -z "${NEWER:-}" ] || cp -a "$NEWER/." "$T/"
if ! v sh -c 'command -v grub-editenv && ls /usr/lib/x86_64-linux-gnu/plymouth/label-pango.so' >/dev/null; then
    mv "$T/etc/resolv.conf" "$T/etc/resolv.conf.original"; cp -L /etc/resolv.conf "$T/etc/resolv.conf"
    v apt-get -q update >/dev/null; v env DEBIAN_FRONTEND=noninteractive apt-get install -qy --no-install-recommends grub-common plymouth plymouth-label >/dev/null 2>&1; mv "$T/etc/resolv.conf.original" "$T/etc/resolv.conf"
fi
v update-alternatives --quiet --install /usr/share/plymouth/themes/default.plymouth default.plymouth /usr/share/plymouth/themes/leven/leven.plymouth 200
v systemctl enable leven-version-start.service leven-version-confirm.service leven-version-watcher.timer >/dev/null 2>&1
# Shorter wait on the login screen to speed up the test
mkdir -p "$T/etc/systemd/system/leven-version-confirm.service.d"; printf '[Service]\nEnvironment=WAIT_SECONDS=45\n' >"$T/etc/systemd/system/leven-version-confirm.service.d/trial.conf"
mkdir -p "$A"
bundle() { # version, after installation
    rm -rf "$P/b"; mkdir -p "$P/b/DEBIAN" "$P/b/etc"; echo "$1" >"$P/b/etc/leven-trial"
    printf 'Package: leven-trial\nVersion: %s\nArchitecture: all\nMaintainer: Trial <trial@example.invalid>\nDescription: Trial updates\n' "$1" >"$P/b/DEBIAN/control"
    printf '#!/bin/sh\nset -e\n[ "$1" = configure ] || exit 0\n%s\n' "$2" >"$P/b/DEBIAN/postinst"; chmod 755 "$P/b/DEBIAN/postinst"; dpkg-deb -b "$P/b" "$P/$1.deb" >/dev/null
}
bundle 1 true
bundle 2dobra 'sleep 8'                                                     # projde
bundle 2dobrz true                                                          # second good one
bundle 2spatna 'exit 1'                                                     # unavailable install
bundle 2jadro 'for j in /boot/vmlinuz-*; do echo nothing >$j; done'             # kernel that cannot be loaded
bundle 2pad 'printf "#!/bin/sh\nexit 1\n" >/usr/lib/systemd/systemd.x; chmod 755 /usr/lib/systemd/systemd.x; mv /usr/lib/systemd/systemd.x /usr/lib/systemd/systemd' # crashes right after start
bundle 2prihlaseni 'printf "#!/bin/sh\nsleep 1000\n" >/usr/bin/leven-greeter'  # login screen never appears
bundle 2zamrz 'printf "[Unit]\nDefaultDependencies=no\nBefore=sysinit.target\n[Service]\nType=oneshot\nTimeoutStartSec=infinity\nExecStart=/bin/sh -c \"echo zamrzam >/dev/console; sleep infinity\"\n[Install]\nWantedBy=sysinit.target\n" >/usr/lib/systemd/system/freeze.service; mkdir -p /etc/systemd/system/sysinit.target.wants; ln -sf /usr/lib/systemd/system/freeze.service /etc/systemd/system/sysinit.target.wants/; rm -f /etc/systemd/system/sysinit.target.wants/leven-version-watcher.timer' # freezes, only the power button helps
cp "$P/1.deb" "$T/tmp/z.deb"; v dpkg -i /tmp/z.deb >/dev/null; rm "$T/tmp/z.deb"
for d in good=2dobra good2=2dobrz badOne=2spatna core=2jadro pad=2pad greeter=2prihlaseni freeze=2zamrz; do f=${d#*=} d=${d%=*}; mkdir -p "$A/$d"; cp "$P/$f.deb" "$A/$d/leven-test_2.deb"; (cd "$A/$d" && dpkg-scanpackages -m . >Packages 2>/dev/null); done
rm -f "$T"/etc/apt/sources.list.d/*; : >"$T/etc/apt/sources.list"; echo 'deb [trusted=yes] copy:/var/cache/test/chosen ./' >"$T/etc/apt/sources.list.d/test.list"
rm -rf "$P"
