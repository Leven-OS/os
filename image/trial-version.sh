#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# System update and rollback in a VM, as root; see docs/specification/11-system-image.md
set -u
base=$(realpath "$1") kind=$2 W=$3/$2 here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$W"; mkdir -p "$W"; qemu-img create -q -f qcow2 -b "$base" -F qcow2 "$W/d.qcow2"
N=/usr/lib/leven-updates bundle=${kind%%-*}; case $bundle in stream|third|drive_full|fullBootloader|initrd) bundle=good;; authSession) bundle=greeter;; esac
CHECK='over() { if [ "$2" = "$3" ]; then echo "OK   $1"; else echo "ERROR $1: je „$2“, má být „$3“"; fi; }'
STATUS='V=$('$N'/leven-version status); h() { sed -n "s/^$1=//p" <<<"$V"; }; Z=$(cat /etc/leven-trial); S=$(cat /var/lib/leven-updates/status)'
prepare() { echo "ln -sfn $1 /var/cache/test/chosen; $N/leven-updates download; cat /var/lib/leven-updates/{status,list}; $N/leven-updates prepare; cat /var/lib/leven-updates/status"; }
PREPARE=$(prepare "$bundle")
RESTART="command=sync; systemctl reboot --no-block"
AFTER_ERROR="command=$CHECK; $STATUS; over 'běží stará verze' \$(h is_running) 1; over 'balíček je starý' \$Z 1; over 'dobrá je stará' \$(h good) 1; over 'nic se nezkouší' \"\$(h candidate)\" ''"
steps=("line=login:" wait=22 "command=$PREPARE" "$RESTART")
case $kind in
good)  steps+=(wait=16 screenshot=progress1 wait=8 screenshot=progress2 "line=2x:login:" wait=25 screenshot=freshOne
        "command=$CHECK; $STATUS; over 'běží nová verze' \$(h is_running) 2; over 'balíček je nový' \$Z 2dobra; over 'nová je potvrzená' \$(h good) 2; over 'nic se nezkouší' \"\$(h candidate)\" ''; over 'stará zůstala' \"\$(h version)\" '1 2'; over 'status' \"\$S\" nothing; over 'nic nespadlo' \"\$(systemctl --failed --no-legend)\" ''; over 'policy-rc.d nezbyl' \$(ls /usr/sbin/policy-rc.d 2>/dev/null | wc -l) 0"
        # Rollback as from the boot menu, with password, user and network changed meanwhile
        "command=echo leven:newer-secret-1 | chpasswd; useradd -m -G sudo grandma; echo '[connection]' >/etc/NetworkManager/system-connections/homeDevice.nmconnection; chmod 600 /etc/NetworkManager/system-connections/homeDevice.nmconnection; mkdir -p /var/lib/bluetooth/AA; touch /var/lib/bluetooth/AA/mouse; getent shadow leven >/home/secret; grub-editenv /boot/version/grub/grubenv set good=1" "$RESTART"
        "line=3x:login:" wait=25
        "command=$CHECK; $STATUS; over 'běží stará verze' \$(h is_running) 1; over 'balíček je starý' \$Z 1; over 'heslo zůstalo nové' \"\$(getent shadow leven)\" \"\$(cat /home/secret)\"; over 'nový člověk zůstal' \"\$(id -nG grandma)\" 'grandma sudo'; over 'síť zůstala' \$(stat -c %a /etc/NetworkManager/system-connections/homeDevice.nmconnection) 600; over 'myš zůstala' \$(ls /var/lib/bluetooth/AA) mouse; over 'nová verze zůstala' \"\$(h version)\" '1 2'; over 'práva hesel' \"\$(stat -c '%a %U:%G' /etc/shadow)\" '640 root:shadow'; over 'nic nespadlo' \"\$(systemctl --failed --no-legend)\" ''"
        "command=$PREPARE; $CHECK; over 'vrácená verze se nenabízí' \$(cat /var/lib/leven-updates/status) nothing"
        "command=$(prepare good2)" "$RESTART" "line=4x:login:" wait=25
        "command=$CHECK; $STATUS; over 'druhá aktualizace' \"\$(h is_running) \$Z \$(h good)\" '3 2dobrz 3'; over 'zůstala ta, ze které se šlo' \"\$(h version)\" '1 3'; over 'člověk zůstal' \$(id -u grandma) 1001");;
# Space runs out only after approval, just before shutdown
drive_full)   steps+=("command=fallocate -l \$((\$(df -BM --output=avail / | tail -1 | tr -dc 0-9) - 1000))M /home/filler; df -h / | tail -1"); steps=("${steps[@]:0:3}" "${steps[4]}" "${steps[3]}" "line=2x:login:" wait=20
        "$AFTER_ERROR; over 'důvod' \"\$S\" 'error spot'; over 'po pokusu nic nezbylo' \"\$(h version)|\$(ls /run/leven-version/disk/version)\" '1|1'");;
fullBootloader) steps=("${steps[@]:0:3}" "command=dd if=/dev/zero of=/boot/version/filler bs=1M 2>/dev/null; df -h /boot/version | tail -1" "${steps[3]}" "line=2x:login:" wait=20
        "$AFTER_ERROR; over 'důvod' \"\$S\" 'error spot'");;
# Truncated boot file, prepared by hand since install would reject it
initrd) steps=("line=login:" wait=22 "command=btrfs subvolume snapshot /run/leven-version/disk/version/1 /run/leven-version/disk/version/2 >/dev/null; mkdir /boot/version/2; cp /boot/version/1/vmlinuz /boot/version/2/; head -c 9000000 /boot/version/1/initrd >/boot/version/2/initrd; echo BrokenOne >/boot/version/2/label; $N/leven-version entries; grub-editenv /boot/version/grub/grubenv set candidate=2 attempts=2; ls /boot/version/2" "$RESTART"
        "line=2x:login:" wait=30 "$AFTER_ERROR; over 'ví o neúspěchu' \$(cat /var/lib/leven-updates/failure) 2; over 'nepovedená je pryč' \"\$(h version)\" 1");;
# Two good, then a bad one: the bootloader must pick by name, not order
third)  steps+=("line=2x:login:" wait=25 "command=$(prepare good2)" "$RESTART" "line=3x:login:" wait=25 "command=$CHECK; $STATUS; over 'třetí verze' \"\$(h is_running) \$Z \$(h version)\" '3 2dobrz 2 3'; $(prepare pad)" "$RESTART"
        "line=4x:login:" wait=30 "command=$CHECK; $STATUS; over 'zpátky na třetí' \"\$(h is_running) \$Z \$(h good)\" '3 2dobrz 3'; over 'ví o neúspěchu' \$(cat /var/lib/leven-updates/failure) 4; over 'version' \"\$(h version)\" '2 3'; over 'nic se nezkouší' \"\$(h candidate)\" ''");;
# User logged in before the mark was made, no restart allowed
authSession) steps+=("line=2x:login:" "command=systemd-run -q -p PAMName=login -p User=leven sleep 900; sleep 3; loginctl list-sessions --no-legend" wait=70
        "command=$CHECK; $STATUS; over 'nerestartoval se' \"\$(h is_running) \$(cut -d. -f1 /proc/uptime | awk '{print (\$1 > 65)}')\" '2 1'; over 'verze je potvrzená' \$(h good) 2; over 'nic se nezkouší' \"\$(h candidate)\" ''; over 'předchozí zůstala' \"\$(h version)\" '1 2'");;
badOne) steps+=("line=2x:login:" wait=20 "$AFTER_ERROR; over 'důvod' \"\$S\" 'error packages'; tail -4 /var/lib/leven-updates/record-errors; over 'selhal opravdu ten balíček' \$(grep -c 'leven-trial package postinst' /var/lib/leven-updates/record-errors) 1; $N/leven-updates download; over 'vadná se nestahuje znovu' \$(cat /var/lib/leven-updates/status) nothing; over 'po pokusu nic nezbylo' \"\$(h version)|\$(ls /run/leven-version/disk/version)|\$(ls /boot/version | paste -sd,)\" '1|1|1,grub,lost+found'");;
greeter) steps+=("line=4x:login:" wait=30 "$AFTER_ERROR; over 'ví o neúspěchu' \$(cat /var/lib/leven-updates/failure) 2; over 'nepovedená je pryč' \"\$(h version)\" 1");;
core|pad) steps+=("line=2x:login:" wait=30 "$AFTER_ERROR; over 'ví o neúspěchu' \$(cat /var/lib/leven-updates/failure) 2; over 'nepovedená je pryč' \"\$(h version)\" 1; $N/leven-updates download; over 'vadná se nestahuje znovu' \$(cat /var/lib/leven-updates/status) nothing");;
freeze)  steps+=("line=1x:zamrzam" wait=3 stream "line=2x:zamrzam" wait=3 stream "line=2x:login:" wait=30 "$AFTER_ERROR; over 'ví o neúspěchu' \$(cat /var/lib/leven-updates/failure) 2; over 'nepovedená je pryč' \"\$(h version)\" 1");;
stream-*) steps+=("line=Starting leven-updates-instal" "wait=${kind#stream-}" stream "line=2x:login:" wait=22
        "$AFTER_ERROR; over 'důvod' \"\$S\" 'error interrupted'" "command=$PREPARE" "$RESTART" "line=3x:login:" wait=25
        "command=$CHECK; $STATUS; over 'podruhé se povede' \"\$(h is_running) \$Z \$(h good)\" '2 2dobra 2'; over 'nic nezbylo' \"\$(ls /run/leven-version/disk/version | paste -sd,)\" '1,2'");;
*) echo "unknown kind $kind"; exit 2;;
esac
SYSTEM=1 SAFELY=1 NAME="-$kind" MEMORY=${MEMORY:-3072} LIMIT=${LIMIT:-300} python3 "$here/machine.py" "$W/d.qcow2" "$W" "${steps[@]}" >"$W/result.txt" 2>&1
echo "== $kind"; grep -aE "^(OK|FAIL)|power cut|Error|exited" "$W/result.txt" | grep -av "na lince: .*login"; rm -f "$W/d.qcow2"
! grep -aqE "^ERROR|Error:" "$W/result.txt" && [ "$(grep -ac '^OK' "$W/result.txt")" -gt 3 ]
