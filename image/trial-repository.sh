#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Updates from a signed Leven repository in a VM, as root: trial-repository.sh <root> <debs> <folder>
# The debs must be built with REPOSITORY_URL=http://10.0.2.2:8787 and the public key of SIGN_KEY (GNUPGHOME).
set -eu
K=$1 debs=$(realpath "$2") W=$(realpath -m "$3") here=$(cd "$(dirname "$0")" && pwd)
: "${SIGN_KEY:?}" "${GNUPGHOME:?}"
rm -rf "$W"; mkdir -p "$W"
old=$(dpkg-deb -f "$(ls "$debs"/leven-calendar_*.deb)" Version); major=${old%.*} patch=${old##*.}
v1=$major.$((patch + 1)) v2=$major.$((patch + 2)) v3=$major.$((patch + 3))

# The same packages under a higher number; $2 is added to the calendar's postinst
repack() {
    local deb d
    mkdir -p "$W/$1"
    for deb in "$debs"/*.deb; do
        d=$(mktemp -d); dpkg-deb -R "$deb" "$d/x"
        sed -i "s/^Version: .*/Version: $1/; s/= $old)/= $1)/g" "$d/x/DEBIAN/control"
        if [ -n "${2:-}" ] && [[ $(basename "$deb") = leven-calendar_* ]]; then printf '#!/bin/sh\n%s\n' "$2" >"$d/x/DEBIAN/postinst"; chmod 755 "$d/x/DEBIAN/postinst"; fi
        dpkg-deb -Zzstd -z1 --root-owner-group -b "$d/x" "$W/$1/$(basename "${deb/_${old}_/_${1}_}")" >/dev/null; rm -rf "$d"
    done
}
echo "packing $v1 $v2 $v3"
repack $v1; repack $v2; repack $v3 'exit 1'
bash "$here/../packages/repository.sh" "$W/repository" stable "$W/$v1"/*.deb
bash "$here/../packages/repository.sh" "$W/repository" trial "$W/$v2"/*.deb
bash "$here/../packages/repository.sh" "$W/repository" broken "$W/$v3"/*.deb
(cd "$W/repository" && exec python3 -m http.server 8787 --bind 127.0.0.1 >"$W/server.log" 2>&1) & server=$!
trap 'kill $server' EXIT

# Keep the computer's Leven source, stand a local archive in for Ubuntu
cat >"$W/preparation.sh" <<P
set -e
S=\$1/etc/apt/sources.list.d/leven.sources; [ -s \$S ] || { echo "the root has no Leven source"; exit 1; }
cp \$S "$W/leven.sources"
bash "$here/trial-version-preparation.sh" "\$1" "\$2"
cp "$W/leven.sources" \$S
mkdir -p "\$2/@cache/test/empty"; : >"\$2/@cache/test/empty/Packages"; ln -sfn empty "\$2/@cache/test/chosen"
P
EXTRA_SCRIPT="$W/preparation.sh" WITHOUT_APPS=1 bash "$here/disk.sh" "$K" "$W/base.img" >"$W/disk.log" 2>&1 || { tail -20 "$W/disk.log"; exit 1; }
qemu-img create -q -f qcow2 -b "$W/base.img" -F raw "$W/d.qcow2"

N=/usr/lib/leven-updates
CHECK='over() { if [ "$2" = "$3" ]; then echo "OK   $1"; else echo "ERROR $1: is „$2“, should be „$3“"; fi; }'
STATUS='V=$('$N'/leven-version status); h() { sed -n "s/^$1=//p" <<<"$V"; }; S=$(cat /var/lib/leven-updates/status); p() { dpkg-query -Wf "\${Version}" $1; }; L() { cut -d" " -f1,3 /var/lib/leven-updates/list; }'
DOWNLOAD="$N/leven-updates download; cat /var/lib/leven-updates/status; grep -c . /var/lib/leven-updates/list; grep -a 'did not answer' /var/lib/leven-updates/record-downloading"
RESTART="command=sync; systemctl reboot --no-block"
SOURCE=/etc/apt/sources.list.d/leven.sources
steps=("line=login:" wait=25
    "command=$CHECK; $DOWNLOAD; $STATUS; over 'new version downloaded' \"\$S\" downloaded; over 'calendar is offered' \"\$(L | grep -x 'leven-calendar $v1')\" 'leven-calendar $v1'; $N/leven-updates prepare" "$RESTART"
    "line=2x:login:" wait=30 screenshot=updated
    "command=$CHECK; $STATUS; over 'runs the new version' \$(h is_running) 2; over 'calendar is new' \$(p leven-calendar) $v1; over 'files are new' \$(p leven-files) $v1; over 'desktop is new' \$(p leven-desktop) $v1; over 'confirmed' \$(h good) 2; over 'nothing failed' \"\$(systemctl --failed --no-legend)\" ''"
    "command=grub-editenv /boot/version/grub/grubenv set good=1" "$RESTART"
    "line=3x:login:" wait=30
    "command=$CHECK; $DOWNLOAD; $STATUS; over 'back in the old version' \"\$(h is_running) \$(p leven-calendar)\" '1 $old'; over 'the returned version is not offered' \"\$S\" nothing"
    "command=$CHECK; cp $SOURCE /root/source; sed -i 's|^URIs:.*|URIs: http://10.0.2.2:1|' $SOURCE; ln -sfn good /var/cache/test/chosen; $DOWNLOAD; $STATUS; over 'our source down, the other still updates' \"\$S \$(L)\" 'downloaded leven-trial 2dobra'; cp /root/source $SOURCE; ln -sfn empty /var/cache/test/chosen"
    "command=$CHECK; sed -i 's/^Suites: .*/Suites: trial/' $SOURCE; $DOWNLOAD; $STATUS; over 'a newer version is offered again' \"\$(L | grep -x 'leven-calendar $v2')\" 'leven-calendar $v2'; $N/leven-updates prepare" "$RESTART"
    "line=4x:login:" wait=30
    "command=$CHECK; $STATUS; over 'runs the newer version' \"\$(h is_running) \$(p leven-calendar) \$(h good)\" '3 $v2 3'"
    "command=$CHECK; sed -i 's/^Suites: .*/Suites: broken/' $SOURCE; $DOWNLOAD; $STATUS; over 'broken version downloaded' \"\$S\" downloaded; $N/leven-updates prepare" "$RESTART"
    "line=5x:login:" wait=30
    "command=$CHECK; $STATUS; over 'broken package leaves the old system' \"\$(h is_running) \$(p leven-calendar) \$S\" '3 $v2 error packages'; $DOWNLOAD; $STATUS; over 'broken version is not offered again' \"\$S\" nothing"
    screenshot=end)
SYSTEM=1 SAFELY=1 NAME=-repository MEMORY=${MEMORY:-3072} LIMIT=${LIMIT:-600} python3 "$here/machine.py" "$W/d.qcow2" "$W" "${steps[@]}" >"$W/result.txt" 2>&1
grep -aE "^(OK|ERROR)|Error|exited" "$W/result.txt"
rm -f "$W/d.qcow2"
! grep -aqE "^ERROR|Error" "$W/result.txt" && [ "$(grep -ac '^OK' "$W/result.txt")" -ge 12 ]
