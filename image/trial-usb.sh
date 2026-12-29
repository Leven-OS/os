#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Image boots from USB with Secure Boot and writes nothing to disk; as root
set -u
here=$(cd "$(dirname "$0")" && pwd); D=$(mktemp -d /var/tmp/flashDrive.XXXX); trap 'rm -rf "$D"' EXIT
# Disk as after Windows (NTFS) and another Linux (swap, ext4)
truncate -s 1G "$D/disk"; printf 'label: gpt\nsize=400M, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7\nsize=200M, type=0657FD6D-A4AB-43C4-84E5-0933C84B4F4F\ntype=0FC63DAF-8483-4772-8E79-3D69D8477DE4\n' | sfdisk -q "$D/disk"
truncate -s 400M "$D/n"; mkntfs -q -F -f "$D/n" >/dev/null 2>&1; truncate -s 200M "$D/s"; mkswap -q "$D/s"; truncate -s 420M "$D/e"; mkfs.ext4 -q "$D/e"
for x in n:1 s:2 e:3; do dd if="$D/${x%:*}" of="$D/disk" bs=512 seek="$(sfdisk -J "$D/disk" | python3 -c "import json,sys; print(json.load(sys.stdin)['partitiontable']['partitions'][${x#*:}-1]['start'])")" conv=notrunc status=none; done
pred=$(sha256sum <"$D/disk")
o() { echo "command=$2 && echo 'O''K    $1' || echo 'FA''IL $1'"; }
SAFELY=1 FLASH_DRIVE=1 DISK=$D/disk python3 "$here/machine.py" "$1" "$2" wait=6 screenshot=0-menu key_cap=down key_cap=ret "line=computer login:" wait=15 \
  "$(o 'Secure Boot je zapnutý' '[ "$(od -An -tu1 -j4 -N1 /sys/firmware/efi/efivars/SecureBoot-*)" -eq 1 ]')" \
  "$(o 'systém běží z USB' 'lsblk -dno TRAN,LABEL | grep -q "usb.*LEVEN"')" \
  "$(o 'disk v počítači je zamčený, i všechny oddíly' '[ "$(lsblk -rno RO /dev/nvme0n1 | sort -u)" = 1 ]')" \
  "$(o 'zápis na něj jádro odmítne' '! dd if=/dev/urandom of=/dev/nvme0n1p1 bs=4096 count=1 conv=fsync 2>/dev/null')" \
  "$(o 'odkládací oddíl se nepoužívá' '! grep -q nvme /proc/swaps')" \
  "$(o 'nic z disku není připojené' '! grep -q nvme /proc/mounts')" \
  text=leven key_cap=ret wait=35 screenshot=1-area "$(o 'plocha naběhne' 'pgrep -u leven leven-shell >/dev/null')" \
  "command=udisksctl info -b /dev/nvme0n1p1 2>&1 | grep -E 'Hint(Ign|Sys)|Error'" \
  "$(o 'v Souborech se disk nenabídne' 'udisksctl info -b /dev/nvme0n1p1 | grep -q "HintIgnore: *true"')" \
  "$(o 'hodiny počítače zůstanou v místním čase' 'grep -q LOCAL /etc/adjtime && timedatectl show -p LocalRTC --value | grep -q yes')" \
  "$(o 'žádná služba nespadla' '[ -z "$(systemctl --failed --no-legend)" ]')" "command=systemctl --failed --no-legend" \
  "command=systemctl poweroff" wait=25 2>&1 | tr -d '\000\r' | grep -aE "^(OK|FAIL|screenshot|machine|●| *Hint|Error)"
[ "$(sha256sum <"$D/disk")" = "$pred" ] && echo "OK    the disk is the same to the last byte after the test" || echo "FAIL the disk changed"
