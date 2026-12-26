#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Installs, checks and removes packages in an isolated Ubuntu: trial.sh <debs>, as root
set -u
deb=$(cd "$1" && pwd) K=/var/tmp/leven-root Z=/var/tmp/leven-base.tar errorCount=0
ID=org.levenos
ok() { echo "OK    $1"; }
error() { echo "FAIL $1"; errorCount=$((errorCount + 1)); }
over() { local n=$1; shift; if "$@" >/tmp/trial-over.txt 2>&1; then ok "$n"; else error "$n"; tail -8 /tmp/trial-over.txt; fi; }
v() { chroot "$K" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 HOME=/root DEBIAN_FRONTEND=noninteractive "$@"; }
disconnect() { umount "$K/proc" "$K/dev/null" "$K/dev/urandom" 2>/dev/null; }
# Delete only when nothing from the host is mounted inside
cleanup() { disconnect; if grep -q " $K" /proc/mounts; then echo "Something is mounted in $K, not deleting"; else rm -rf "$K"; fi; }
trap cleanup EXIT
status() { ( cd "$K" && find etc usr var boot opt srv -xdev \( -path var/lib/dpkg -o -path var/lib/apt -o -path var/cache -o -path var/log \) -prune -o -print | sort ) >"$1"; }

[ -f "$Z" ] || mmdebstrap --variant=apt --components=main,universe resolute "$Z" || exit 1
cleanup; mkdir -p "$K"; tar -xf "$Z" -C "$K" --exclude=./dev/* || exit 1
mkdir -p "$K/proc" "$K/dev" "$K/packages"; mount -t proc proc "$K/proc"
for d in null urandom; do touch "$K/dev/$d"; mount --bind "/dev/$d" "$K/dev/$d"; done
cp /etc/resolv.conf "$K/etc/resolv.conf"; cp "$deb"/*.deb "$K/packages/"
printf '#!/bin/sh\nexit 101\n' >"$K/usr/sbin/policy-rc.d"; chmod 755 "$K/usr/sbin/policy-rc.d"
v apt-get update -qq || exit 1

foreign=$(for f in "$deb"/*.deb; do dpkg-deb -f "$f" Depends; done | tr ',' '\n' | sed 's/|.*//;s/(.*//;s/ //g' | grep -v '^leven-' | grep . | sort -u)
over "third-party dependencies are in the Ubuntu archive" v apt-get install -y -qq --no-install-recommends $foreign
status /tmp/trial-pred.txt; cp "$K/etc/greetd/config.toml" /tmp/trial-greetd.toml

over "all packages install" v sh -c 'apt-get install -y -qq --no-install-recommends /packages/*.deb'
over "nothing is broken" v dpkg --audit
newer=$(v sh -c 'for f in /packages/*.deb; do dpkg-deb -f $f Package; done')
over "package files match" v dpkg --verify $newer
for f in $(v dpkg -L $newer | grep -E '^/usr/(bin/|lib/.*(\.so$|libexec/))' | sort -u); do
  [ -f "$K$f" ] || continue
  head -c4 "$K$f" | grep -q ELF || continue
  v ldd "$f" 2>&1 | grep -q 'not found' && { error "$f is missing a library"; v ldd "$f" | grep 'not found'; }
done
ok "program libraries checked"
while read -r m; do
  [ -e "$K/usr/lib/x86_64-linux-gnu/qt6/qml/${m//.//}" ] || error "missing QML module $m"
done < <(cat "$(dirname "$0")/modules.txt")
ok "QML modules checked"
for f in "$K"/usr/share/applications/$ID.*.desktop; do
  p=$(sed -n 's/^Exec=\([^ ]*\).*/\1/p' "$f" | head -1); v sh -c "command -v $p" >/dev/null || error "${f##*/} runs $p, which is not here"
done
ok "launchers checked"
# Icons skipped, their images contain their authors' paths
paths=$(v dpkg -L $newer | grep -v '^/usr/share/icons' | sort -u | while read -r f; do [ -f "$K$f" ] && grep -la "/home/" "$K$f"; done)
if [ -z "$paths" ]; then ok "no paths from the build machine anywhere"; else error "paths from the build:"; echo "$paths" | head; fi

# Enable our login screen and remove the package: login must keep working
over "the login screen can be enabled" v /usr/lib/x86_64-linux-gnu/libexec/leven-greeter-apply turn_on
over "the settings point to ours" grep -q leven-greeter-session "$K/etc/greetd/config.toml"
over "the packages can be removed" v apt-get purge -y -qq $newer
over "the original login is back" cmp /tmp/trial-greetd.toml "$K/etc/greetd/config.toml"
status /tmp/trial-po.txt
zbylo=$(comm -13 /tmp/trial-pred.txt /tmp/trial-po.txt)
if [ -z "$zbylo" ]; then ok "nothing left after removal"; else error "left after removal:"; echo "$zbylo" | head -40; fi
isMissing=$(comm -23 /tmp/trial-pred.txt /tmp/trial-po.txt)
if [ -z "$isMissing" ]; then ok "nothing else disappeared"; else error "something not ours disappeared:"; echo "$isMissing" | head -20; fi
echo "failures: $errorCount"; [ "$errorCount" = 0 ]
