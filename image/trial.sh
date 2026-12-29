#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Walks the built image in a VM: boot, login, desktop, lock, crashes, shutdown; as root
set -u
here=$(cd "$(dirname "$0")" && pwd) iso=$1 ven=$2; rm -rf "$ven"
U='sudo -u leven env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus'
o() { echo "command=$2 && echo 'O''K    $1' || echo 'FA''IL $1'"; }
python3 "$here/machine.py" "$iso" "$ven" wait=4 key_cap=down key_cap=ret "line=computer login:" wait=12 screenshot=1-choice \
  "$(o 'žádná služba nespadla' '[ -z "$(systemctl --failed --no-legend)" ]')" \
  "$(o 'po startu je volba instalovat nebo vyzkoušet' 'pgrep -u leven -f "leven-installer --setup" >/dev/null && ! pgrep -u leven leven-shell >/dev/null')" \
  key_cap=right key_cap=ret wait=7 "$(o 'plochu nezakrývá obrázek Plasmy' '! pgrep ksplashqml >/dev/null')" screenshot=2-immediateLimit wait=20 screenshot=2-area "$(o 'Vyzkoušet otevře plochu' 'pgrep -u leven leven-shell >/dev/null && ! pgrep -u leven -f "leven-installer --setup" >/dev/null')" \
  "$(o 'žádná služba člověka nespadla' '[ -z "$(systemctl --user -M leven@ --failed --no-legend)" ]')" \
  "$(o 'nový člověk má svoje složky' '[ -d /home/leven/Documents ]')" \
  "$(o 'the system is English' 'grep -qx LANG=en_US.UTF-8 /etc/locale.conf')" \
  "$(o 'the installer is on the desktop' '[ -x /home/leven/Desktop/org.levenos.installer.desktop ]')" \
  "$(o 'the live user has no password' 'passwd -S leven | grep -q "^leven NP"')" \
  "$(o 'sudo asks for nothing' 'su leven -c "sudo -n true"')" \
  "$(o 'an administrator action asks for nothing' "rm -f /root/allowed; timeout 20 systemd-run -q --wait --machine=leven@ --user pkexec touch /root/allowed; [ -e /root/allowed ]")" \
  "$(o 'the live clock is not tied to a country' 'readlink /etc/localtime | grep -q UTC')" \
  "$(o 'síť funguje' 'getent hosts archive.ubuntu.com >/dev/null')" \
  "$(o 'Obchod odpovídá' "$U timeout 25 busctl --user call org.levenos.Installation /Installation org.levenos.Installation status >/dev/null")" \
  "$(o 'Obchod zná Firefox i LibreOffice jako společné' "$U busctl --user --json=short call org.levenos.Installation /Installation org.levenos.Installation status | python3 -c 'import json,sys; n=json.loads(json.load(sys.stdin)[\"data\"][0])[\"installed\"]; sys.exit(not all(n[i][\"system\"] for i in (\"org.mozilla.firefox\", \"org.libreoffice.LibreOffice\")))'")" \
  "$(o 'odkazy otevírá Firefox' "$U XDG_CURRENT_DESKTOP=KDE KDE_SESSION_VERSION=6 XDG_DATA_DIRS=/usr/share/org.levenos:/var/lib/flatpak/exports/share:/usr/share xdg-mime query default x-scheme-handler/https | grep -q firefox")" \
  "command=$U systemd-run --user -q kde-open https://archive.ubuntu.com" wait=25 screenshot=2-firefox "$(o 'Firefox se otevře' 'pgrep -f firefox-bin >/dev/null || pgrep -x firefox >/dev/null')" "command=pkill -f firefox" \
  "$(o 'nic se nehádá o jméno na sběrnici' '! journalctl -b | grep -q "Two services allocated"')" \
  "command=free -m | awk '/^Mem/{print \"PAMĚŤ \" \$3 \" MB\"}'" key_cap=meta_l wait=4 screenshot=3-menu key_cap=esc \
  "command=loginctl lock-session \$(loginctl --no-legend | awk '\$3==\"leven\"&&\$4==\"seat0\"{print \$1}')" wait=8 screenshot=4-lockscreen \
  key_cap=spc wait=2 key_cap=ret wait=6 "$(o 'a locked screen lets the live user back without a password' '! pgrep kscreenlocker >/dev/null')" \
  "command=for i in 1 2 3 4 5; do pkill -9 -x leven-shell; sleep 3; done" wait=12 screenshot=5-rescue "$(o 'po pádech nastoupí záchranný panel' 'pgrep -x plasmashell >/dev/null')" \
  "command=$U busctl --user call org.kde.Shutdown /Shutdown org.kde.Shutdown logout" wait=15 screenshot=6-signout "$(o 'po odhlášení je zpátky přihlášení' 'pgrep -x leven-greeter >/dev/null && ! pgrep -u leven kwin_wayland >/dev/null')" \
  key_cap=ret wait=25 "$(o 'druhé přihlášení bez hesla vrátí náš panel' 'pgrep -u leven leven-shell >/dev/null')" screenshot=7-podruhe \
  "command=systemctl poweroff" wait=25 wait=1 2>&1 | tr -d '\000\r' | grep -aE "^(OK|FAIL|PAMĚŤ|screenshot|machine)"
