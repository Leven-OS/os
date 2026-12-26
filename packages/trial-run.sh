#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs click tests on programs unpacked from built packages: <debs> <input> <screenshots>
set -e
deb=$(cd "$1" && pwd) developmentPackages=$(cd "$2" && pwd) ven=$(mkdir -p "$3"; cd "$3" && pwd); shift 3
here=$(cd "$(dirname "$0")" && pwd) r=$HOME/.cache/leven-extracted; rm -rf "$r"; mkdir -p "$r/root" "$r/b"
for f in "$deb"/*.deb; do dpkg-deb -x "$f" "$r/root"; done
u=$r/root/usr l=$r/root/usr/lib/x86_64-linux-gnu
ln -s "$u"/bin/* "$r/b/"; ln -s "$l/qt6/plugins" "$r/b/plugins"; ln -s "$l/qt6/qml" "$r/b/qml"; ln -s "$u/share" "$r/b/share"
ln -s "$u"/share/*/config "$r/b/config"
# Absolute paths are valid only after install, point them into the unpacked folder
sed -i "s|^Exec=/usr/bin/|Exec=$u/bin/|" "$u"/share/dbus-1/services/*.service "$u"/share/applications/*.desktop
# Clicking tools are not shipped
ln -s "$developmentPackages"/input "$developmentPackages"/fake-input* "$r/b/"
export BUILD=$r/b
for s in "$@"; do echo "== $s"; mkdir -p "$ven/$s"; timeout 280 bash "$here/../test-linux/shell.sh" "$here/../test-linux/scenario-$s.sh" "$ven/$s" 2>&1 | grep -a "^OK\|^ERROR\|shell "; done
