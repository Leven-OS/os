#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Admin password prompt against real polkit, inside the image; as root
set -u
here=$(cd "$(dirname "$0")" && pwd)
o() { echo "command=$2 && echo 'O''K    $1' || echo 'FA''IL $1'"; }
submitRequest() { echo "command=rm -f /tmp/code /root/allowed; systemd-run -q --machine=leven@ --user sh -c 'pkexec touch /root/allowed; echo \$? >/tmp/code'"; }
timeout 280 python3 "$here/machine.py" "$1" "$2" wait=4 key_cap=down key_cap=ret "line=computer login:" wait=15 text=leven key_cap=ret wait=35 \
  "command=rm /etc/polkit-1/rules.d/49-leven-live.rules; echo leven:leven | chpasswd" wait=3 \
  "$(o 'žádosti přijímá náš hlídač' 'pgrep -u leven -f leven-authprompt-watcher >/dev/null')" \
  "$(o 'okno KDE neběží' '! pgrep -f polkit-kde >/dev/null')" \
  "command=grep -hE VmRSS /proc/\$(pgrep -f leven-authprompt-watcher)/status" \
  "$(submitRequest)" wait=5 screenshot=secret-window text=wrongPassword key_cap=ret wait=5 screenshot=secret-is_bad \
  "$(o 'špatné heslo nepovolí a ptá se znovu' '[ ! -e /root/allowed ] && [ ! -e /tmp/code ]')" \
  text=leven key_cap=ret wait=4 screenshot=secret-allowed "$(o 'správné heslo povolí' '[ -e /root/allowed ] && grep -qx 0 /tmp/code')" \
  "$(submitRequest)" wait=5 key_cap=esc wait=3 "$(o 'Esc zamítne' '[ ! -e /root/allowed ] && grep -qxE "126|127" /tmp/code')" "command=echo CODE \$(cat /tmp/code)" \
  key_cap=volumedown wait=1 screenshot=key_cap-loudness \
  "$(o 'žádná služba nespadla' '[ -z "$(systemctl --failed --no-legend; systemctl --user -M leven@ --failed --no-legend)" ]')" \
  "command=systemctl --user -M leven@ --failed --no-legend; journalctl -b --no-pager | grep -i authprompt | tail -5" \
  "command=systemctl poweroff" wait=20 2>&1 | tr -d '\000\r' | grep -aE "^(OK|FAIL|screenshot|machine|●|VmRSS|CODE)|authprompt"
