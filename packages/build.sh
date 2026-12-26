#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds all packages in the test Linux into ~/balicky; "build.sh cisto" from scratch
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
rm -f "$goal"/*.deb "$goal"/*.ddeb
cd "$d"; rm -rf debian/tmp debian/leven-*/ debian/.debhelper debian/debhelper-build-stamp debian/files
DEB_BUILD_OPTIONS="parallel=${CORES:-6} noautodbgsym" nice dpkg-buildpackage -b -nc -us -uc
ls -la "$goal"/*.deb
