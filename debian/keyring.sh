#!/bin/sh
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Fills the leven-keyring package, $1 is its root
set -e
[ -n "${REPOSITORY_URL:-}" ] || { echo "leven-keyring: no REPOSITORY_URL, built empty"; exit 0; }
[ -s "${REPOSITORY_KEY:-}" ] || { echo "leven-keyring: REPOSITORY_KEY must be the public key file" >&2; exit 1; }
if grep -q "PRIVATE KEY" "$REPOSITORY_KEY"; then echo "leven-keyring: that is a private key" >&2; exit 1; fi
K=/usr/share/keyrings/leven-archive-keyring
case $(head -c 5 "$REPOSITORY_KEY") in -----) K=$K.asc;; *) K=$K.gpg;; esac
install -D -m644 "$REPOSITORY_KEY" "$1$K"
mkdir -p "$1/etc/apt/sources.list.d" "$1/etc/apt/preferences.d"
printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: main\nSigned-By: %s\n' "$REPOSITORY_URL" "${REPOSITORY_CHANNEL:-stable}" "$K" >"$1/etc/apt/sources.list.d/leven.sources"
# Only our own packages may come from our repository
printf 'Package: *\nPin: release o=Leven\nPin-Priority: -1\n\nPackage: leven-*\nPin: release o=Leven\nPin-Priority: 500\n' >"$1/etc/apt/preferences.d/leven"
