#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds all packages in the test Linux into ~/packages; "build.sh clean" from scratch.
# VERSION=26.12.1 overrides debian/changelog. REPOSITORY_URL, REPOSITORY_KEY (public key file) and
# REPOSITORY_CHANNEL fill leven-keyring, without them installed computers get no Leven updates.
set -e
sourceRef=$(cd "$(dirname "$0")/../.." && pwd) goal=$HOME/packages d=$HOME/packages/leven
mkdir -p "$goal"; [ "$1" != clean ] || rm -rf "$d"
mkdir -p "$d"
# Changed files get the current time, otherwise the build could miss the change
rsync -a --no-times --checksum --delete --exclude=/.git --exclude=/.claude --exclude=/docs --exclude=/cizi --exclude=/build --exclude=/obj-* --exclude=/debian/tmp --exclude=/debian/.debhelper \
    --exclude='/debian/leven-*/' --exclude='/debian/*.substvars' --exclude='/debian/*.debhelper*' --exclude=/debian/files "$sourceRef"/ "$d"/
# Windows does not keep file permissions
find "$d" -path "$d/build" -prune -o -type f -perm /111 -exec chmod 644 {} +
chmod 755 "$d/debian/rules"
if [ -n "${VERSION:-}" ]; then
    { printf 'leven (%s) resolute; urgency=medium\n\n  * Build.\n\n -- Leven OS contributors <authors@example.invalid>  %s\n\n' "$VERSION" "$(date -R)"; cat "$sourceRef"/debian/changelog; } >"$d/debian/changelog"
fi
rm -f "$goal"/*.deb "$goal"/*.ddeb
# Test builds trade a few percent of size for speed; a build with our repository is for publishing
[ -n "${REPOSITORY_URL:-}" ] || export DPKG_DEB_COMPRESSOR_LEVEL=${DPKG_DEB_COMPRESSOR_LEVEL:-6}
cd "$d"; rm -rf debian/tmp debian/leven-*/ debian/.debhelper debian/debhelper-build-stamp debian/files
DEB_BUILD_OPTIONS="parallel=${CORES:-6} noautodbgsym" nice dpkg-buildpackage -b -nc -us -uc
# PIN sign-in comes from the frozen sources, which the copy above and the public repositories leave out
if [ -f "$sourceRef/tools/hello/build.sh" ]; then
    BUILD=${HELLO_BUILD:-$HOME/build-hello} bash "$sourceRef/tools/hello/build.sh"
    cp "${HELLO_BUILD:-$HOME/build-hello}"/out/leven-hello_*.deb "$goal"/
fi
# Not part of our source package: a third party's program from its own pinned source
bash "$sourceRef"/tools/packages/zerotier.sh "$goal"
ls -la "$goal"/*.deb
