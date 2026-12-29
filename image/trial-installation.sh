#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Install from USB to a VM disk with Secure Boot, as root: iso <kind> <folder>
set -u
iso=$(realpath "$1") kind=$2 W=$3/$2 here=$(cd "$(dirname "$0")" && pwd); method=${kind%%-*}; stream=; [ "$method" = "$kind" ] || stream=${kind#*-}
mkdir -p "$3"; W=$(realpath -m "$W"); [ ! -e "$W" ] || { echo "Folder $W already exists, choose another one"; exit 1; }; mkdir -p "$W"; D=$W/disk
truncate -s 64G "$D"
if [ "$method" = beside ]; then
    printf 'label: gpt\nsize=100M, type=U\nsize=16M, type=E3C9E316-0B5C-4DB8-817D-F92DF00215AE\nsize=4G, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7\n' | sfdisk -q "$D"
    truncate -s 100M "$W/efi"; mkfs.vfat -F32 "$W/efi" >/dev/null; mkdir -p "$W/w/EFI/Microsoft/Boot" "$W/w/EFI/Boot"
    head -c 1500000 /dev/urandom >"$W/w/EFI/Microsoft/Boot/bootmgfw.efi"; cp "$W/w/EFI/Microsoft/Boot/bootmgfw.efi" "$W/w/EFI/Boot/bootx64.efi"; mcopy -s -i "$W/efi" "$W/w/EFI" ::/
    truncate -s 4G "$W/ntfs"; mkntfs -q -F -f "$W/ntfs" >/dev/null 2>&1
    z() { sfdisk -J "$D" | python3 -c "import json,sys; print(json.load(sys.stdin)['partitiontable']['partitions'][$1]['start'])"; }
    dd if="$W/efi" of="$D" bs=512 seek="$(z 0)" conv=notrunc,sparse status=none; dd if="$W/ntfs" of="$D" bs=512 seek="$(z 2)" conv=notrunc,sparse status=none
fi
# From disk start to end of Windows, minus partition table and boot partition
fingerprint() { [ "$method" = beside ] || return 0; dd if="$D" bs=1M skip=101 count=4111 status=none | sha256sum; mdir -b -/ -i "$D@@1M" ::/EFI/Microsoft ::/EFI/Boot 2>/dev/null | grep -i '\.efi' | tr -d '\r' | while read -r f; do mtype -i "$D@@1M" "$f" | sha256sum; done; sfdisk -d "$D" | grep -E "^$D[123] " ; }
[ "$method" = beside ] && fingerprint >"$W/pred"
o() { echo "command=$2 && echo 'O''K    $1' || echo 'FA''IL $1'"; }
P=/usr/lib/leven-installer/leven-installer-helper
[ "$method" = entire ] && zj=entire || zj=vacant
Z="{\"disk\":\"/dev/nvme0n1\",\"method\":\"$zj\",\"name\":\"Jana Nováková\",\"account\":\"jana\",\"secret\":\"Tajné:secret 1\",\"computer\":\"jana-pc\",\"language\":\"cs_CZ.UTF-8\",\"keyboard\":[\"cz\"],\"timezone\":\"Europe/Prague\"}"
START=(wait=6 key_cap=down key_cap=ret "line=computer login:" wait=6)
LAUNCH="command=$P drives | python3 -c 'import json,sys; z=json.loads(sys.argv[1]); z[\"fingerprint\"]=json.load(sys.stdin)[\"drives\"][0][\"fingerprint\"]; json.dump(z,open(\"/run/z\",\"w\"))' '$Z'; systemd-run -q --unit=inst sh -c '$P install </run/z >/run/progress 2>&1; echo INSTALLATION END >/dev/ttyS0'"
machine() { SAFELY=1 MEMORY=${MEMORY:-3072} NAME="i$kind" DISK=$D VARS=$W/vars LIMIT=${LIMIT:-900} python3 "$here/machine.py" "$iso" "$W/$1" "${@:2}" 2>&1 | tr -d '\000\r' >"$W/$1.txt"; grep -aE "^(OK|FAIL|machine|power)" "$W/$1.txt"; }
if [ -n "$stream" ]; then
    machine outage "${START[@]}" "$LAUNCH" "wait=$stream" "command=tail -1 /run/progress" turnOff
    if [ "$method" = beside ]; then fingerprint >"$W/po-vypadku"; cmp -s "$W/pred" "$W/po-vypadku" && echo "OK    Windows is unchanged after the power cut" || echo "FAIL the power cut changed Windows"; fi
fi
machine installation "${START[@]}" "command=$P drives" "$LAUNCH" "line=INSTALLATION END" "command=cut -c1-200 /run/progress | tail -4; systemctl show inst -p CPUUsageNSec 2>/dev/null; journalctl -b -o short-monotonic -u inst --no-pager | tail -2" \
    "$(o 'instalace doběhla' 'grep -q done /run/progress')" "$(o 'disk je po ní zase zamčený' '[ "$(lsblk -dno RO /dev/nvme0n1)" -eq 1 ]')" \
    "command=lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,LABEL /dev/nvme0n1; efibootmgr" \
    "command=n=\$([ $zj = entire ] && echo 2 || echo 4); echo nvme0n1 >/run/leven-installer/goal; blockdev --setrw /dev/nvme0n1 /dev/nvme0n1p\$n; mkdir -p /run/m; mount /dev/nvme0n1p\$n /run/m && grub-editenv /run/m/grub/grubenv set 'extra=console=ttyS0,115200 console=tty1 systemd.debug_shell=ttyS1 plymouth.ignore-serial-consoles' && umount /run/m && sync && echo line zapnutá" \
    "$(o 'žádná služba nespadla' '[ -z "$(systemctl --failed --no-legend)" ]')" "command=systemctl poweroff" wait=12
if [ "$method" = beside ]; then fingerprint >"$W/po"; cmp -s "$W/pred" "$W/po" && echo "OK    Windows is the same to the last byte, its boot files too" || { echo "FAIL the installation changed Windows"; diff "$W/pred" "$W/po" | head -5; }; fi
# As if power failed right after writing the boot entry: partitions keep temporary names
[ "$method" = beside ] && for n in 4 5; do sfdisk -q --part-label "$D" $n leven-installation; done
menu=(wait=4); [ "$method" = beside ] && menu=(wait=6 screenshot=0-menu)
LIMIT=200 WITHOUT_FLASH=1 machine system "${menu[@]}" wait=5 screenshot=1-intro "line=jana-pc login:" wait=25 screenshot=2-greeter \
    "$(o 'běží z nainstalovaného disku, verze 1' 'grep -q leven.version=1 /proc/cmdline && findmnt -no FSTYPE,OPTIONS / | grep -q "btrfs.*subvol=/version/1"')" \
    "$(o 'Secure Boot zůstal zapnutý' '[ "$(od -An -tu1 -j4 -N1 /sys/firmware/efi/efivars/SecureBoot-*)" -eq 1 ]')" \
    "$(o 'účet je založený a je správce' 'id -nG jana | grep -qw sudo && getent passwd jana | grep -q Nov')" \
    "$(o 'zkušební člověk je pryč' '! id leven >/dev/null 2>&1')" \
    "$(o 'no rule of the live user stayed' '! ls /etc/sudoers.d/leven-live /etc/polkit-1/rules.d/49-leven-live.rules >/dev/null 2>&1')" \
    "$(o 'úvodní volba v počítači nezůstala' '! grep -q initial_session /etc/greetd/config.toml && pgrep -x leven-greeter >/dev/null')" \
    "$(o 'instalátor v počítači nezůstal' '! ls /usr/bin/leven-installer /usr/lib/leven-installer >/dev/null 2>&1')" \
    "$(o 'počítač má vlastní označení' '[ -s /etc/machine-id ]')" \
    "$(o 'oddíly se připojily' 'mountpoint -q /home && mountpoint -q /boot/version && mountpoint -q /boot/efi && mountpoint -q /var/lib/flatpak')" \
    "$(o 'dodané aplikace jsou na místě' 'flatpak list --system --app --columns=application | grep -q firefox')" \
    "$(o 'aktualizace systému verzi zná' '/usr/lib/leven-updates/leven-version status | grep -q ^good=1')" \
    "$(o 'oddíly mají konečná jména' '! lsblk -rno PARTLABEL /dev/nvme0n1 | grep -q leven-installation && [ "$(sfdisk --part-label /dev/nvme0n1 5)" = "$([ '"$method"' = beside ] && echo leven-system)" ]')" \
    "$(o 'compressed memory is on' 'grep -q zram0 /proc/swaps')" \
    "$(o 'klávesnice je česká' 'localectl status | grep -q "X11 Layout: cz"')" \
    "$(o 'clock' "grep -q $([ $zj = entire ] && echo UTC || echo LOCAL) /etc/adjtime")" \
    "text=Tajn" screenshot=3-secret "$(o 'žádná služba nespadla' '[ -z "$(systemctl --failed --no-legend)" ]')" "command=systemctl --failed --no-legend; systemd-analyze; free -m; df -h / /boot/version; cat /proc/cmdline" "command=systemctl poweroff" wait=10
echo "== $kind end"
