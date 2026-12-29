#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Signed apt repository in a folder, ready for any web server.
#   repository.sh <folder> <channel> <deb>...      add packages to a channel
#   repository.sh <folder> <channel> --from <other> promote the same files, nothing is rebuilt
# SIGN_KEY is the key fingerprint (GNUPGHOME as usual), VALID_DAYS defaults to 60.
set -euo pipefail
[ $# -ge 3 ] && [ -n "${SIGN_KEY:-}" ] || { sed -n 's/^#   //p;s/^# SIGN_KEY/SIGN_KEY/p' "$0" >&2; exit 2; }
R=$(realpath -m "$1") channel=$2; shift 2
D=$R/dists/$channel list=$R/channels/$channel
mkdir -p "$R/pool" "$R/channels" "$D/main/binary-amd64"; touch "$list"
if [ "$1" = --from ]; then
    # The channel itself as source only signs again, for a later Valid-Until
    [ "$2" = "$channel" ] || cp "$R/channels/$2" "$list"
else
    for deb; do
        name=$(dpkg-deb -f "$deb" Package)_$(dpkg-deb -f "$deb" Version)_$(dpkg-deb -f "$deb" Architecture).deb
        # A published file never changes, a fix is a higher number
        if [ -e "$R/pool/$name" ]; then cmp -s "$deb" "$R/pool/$name" || { echo "$name is already published with other content" >&2; exit 1; }
        else install -m644 "$deb" "$R/pool/$name"; fi
        grep -qxF "pool/$name" "$list" || echo "pool/$name" >>"$list"
    done
fi
all=$(cd "$R" && dpkg-scanpackages -m pool 2>/dev/null)
awk -v RS= -v ORS='\n\n' 'NR==FNR {n = split($0, f, "\n"); for (i = 1; i <= n; i++) want[f[i]] = 1; next}
    match($0, /\nFilename: [^\n]*/) && (substr($0, RSTART + 11, RLENGTH - 11) in want)' "$list" - <<<"$all" >"$D/main/binary-amd64/Packages"
gzip -9nkf "$D/main/binary-amd64/Packages"
{
    printf 'Origin: Leven\nLabel: Leven\nSuite: %s\nCodename: %s\nArchitectures: amd64\nComponents: main\n' "$channel" "$channel"
    echo "Date: $(date -Ru)"; echo "Valid-Until: $(date -Ru -d "+${VALID_DAYS:-60} days")"; echo SHA256:
    for f in main/binary-amd64/Packages main/binary-amd64/Packages.gz; do echo " $(sha256sum "$D/$f" | cut -d' ' -f1) $(stat -c%s "$D/$f") $f"; done
} >"$D/Release"
gpg --batch --yes -u "$SIGN_KEY" --clearsign -o "$D/InRelease" "$D/Release"
gpg --batch --yes -u "$SIGN_KEY" --armor --detach-sign -o "$D/Release.gpg" "$D/Release"
echo "$channel: $(grep -c '^Package:' "$D/main/binary-amd64/Packages") packages in $R"
