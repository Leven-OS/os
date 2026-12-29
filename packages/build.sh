#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds all packages of Leven OS into ~/packages: build.sh [repository...], "clean" from scratch.
# Repositories lying next to os are built as they are, missing ones are cloned at the tag in versions.txt.
# VERSION=26.12.7 overrides debian/changelog. REPOSITORY_URL, REPOSITORY_KEY (public key file) and
# REPOSITORY_CHANNEL fill leven-keyring, without them installed computers get no Leven updates.
# EXTRA_DEBS=<folder> adds ready packages that are not built from these repositories.
set -euo pipefail
os=$(cd "$(dirname "$(realpath "$0")")/.." && pwd)
sources=${SOURCES:-$(dirname "$os")} goal=${GOAL:-$HOME/packages}
work=$goal/work
if [ "${1:-}" = clean ]; then rm -rf "$work"; shift; fi
mkdir -p "$work"
[ $# != 0 ] || rm -f "$goal"/*.deb
# Test builds trade a few percent of size for speed; a build with our repository is for publishing
[ -n "${REPOSITORY_URL:-}" ] || export DPKG_DEB_COMPRESSOR_LEVEL=${DPKG_DEB_COMPRESSOR_LEVEL:-6}

# Copies a local repository or clones its pinned tag
fetch() {
    local name=$1 tag=$2 from=$sources/$1
    [ "$name" != os ] || from=$os
    if [ -d "$from" ]; then
        # Changed files get the current time, otherwise the build could miss the change
        rsync -a --no-times --checksum --delete --exclude=/.git --exclude=/build --exclude=/obj-* --exclude=/debian/tmp --exclude=/debian/.debhelper \
            --exclude='/debian/leven-*/' --exclude='/debian/*.substvars' --exclude='/debian/*.debhelper*' --exclude=/debian/files "$from"/ "$work/$name"/
    else
        rm -rf "$work/$name"
        git clone -q --depth 1 --branch "$tag" "${ORGANIZATION:-https://github.com/Leven-OS}/$name.git" "$work/$name"
    fi
}
fetch os ''
while read -r name tag; do fetch "$name" "$tag"; done < <(grep -v '^#' "$os/versions.txt")

names=${*:-$(grep -v '^#' "$os/versions.txt" | cut -d' ' -f1) os}
for name in $names; do
    d=$work/$name
    [ -f "$d/debian/control" ] || continue
    echo "== $name"
    # Windows does not keep file permissions
    find "$d" -path "$d/build" -prune -o -type f -perm /111 -exec chmod 644 {} +
    chmod 755 "$d/debian/rules"
    if [ -n "${VERSION:-}" ]; then
        source=$(sed -n '1s/ .*//p' "$d/debian/changelog")
        { printf '%s (%s) resolute; urgency=medium\n\n  * Build.\n\n -- Leven OS contributors <authors@example.invalid>  %s\n\n' "$source" "$VERSION" "$(date -R)"
          cat "$d/debian/changelog"; } >"$d/debian/changelog.new"
        mv "$d/debian/changelog.new" "$d/debian/changelog"
    fi
    (cd "$d"; rm -rf debian/tmp debian/leven-*/ debian/.debhelper debian/debhelper-build-stamp debian/files
     PARTS=$work DEB_BUILD_OPTIONS="parallel=${CORES:-6} noautodbgsym" nice dpkg-buildpackage -b -nc -us -uc)
    mv "$work"/*.deb "$goal"/
    rm -f "$work"/*.buildinfo "$work"/*.changes "$work"/*.ddeb
done
[ -z "${EXTRA_DEBS:-}" ] || cp "$EXTRA_DEBS"/*.deb "$goal"/
# Not part of our source packages: a third party's program from its own pinned source
[ $# != 0 ] || bash "$os/packages/zerotier.sh" "$goal"
ls -la "$goal"/*.deb
