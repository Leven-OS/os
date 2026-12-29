#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Disk image of an installed system for update tests, as root: disk.sh <root> <disk.img>
# With EXTRA_SCRIPT the test machine needs a serial console, so EXTRA defaults to it.
set -euo pipefail
[ -z "${EXTRA_SCRIPT:-}" ] || EXTRA=${EXTRA:-"console=ttyS0,115200 console=tty1 systemd.debug_shell=ttyS1"}
K=$(cd "$1" && pwd) V=$(realpath -m "$2") here=$(cd "$(dirname "$0")" && pwd) M=${MOUNT:-/run/leven-disk} B=${DOWNLOADS:-/var/tmp/leven-image-downloads}/bootloader
case $V in /dev/*) echo "To a file only"; exit 1;; esac
rm -f "$V"; truncate -s "${EXTENT:-24G}" "$V"
sfdisk -q "$V" <<<$'label: gpt\nsize=512M, type=U\nsize=2G, type=L\ntype=L'
loops=(); end() { umount -R $M 2>/dev/null || true; for s in "${loops[@]}"; do losetup -d "$s" || true; done; }; trap end EXIT
while read -r od how_many; do loops+=("$(losetup -f --show -o $((od * 512)) --sizelimit $((how_many * 512)) "$V")"); done < <(sfdisk -d "$V" | sed -n 's/.*start= *\([0-9]*\), size= *\([0-9]*\),.*/\1 \2/p')
E=${loops[0]} S=${loops[1]} R=${loops[2]}
mkfs.vfat -n LEVEN-EFI "$E" >/dev/null; mkfs.ext4 -q -L LEVEN-START "$S"; mkfs.btrfs -q -L LEVEN "$R"
mkdir -p $M; mount -o compress=zstd:1 "$R" $M; mkdir $M/version; for s in version/1 @root @local @home @log @cache @flatpak; do btrfs subvolume create "$M/$s" >/dev/null; done
T=$M/version/1
tar -C "$K" --one-file-system --xattrs --acls -cf - --exclude=./var/lib/flatpak/'*' --exclude=./var/cache/'*' --exclude=./var/log/'*' --exclude=./home/'*' . | tar -C "$T" --xattrs --acls -xf -
cp -a "$K/home/." $M/@home/; cp -a "$K/root/." $M/@root/; cp -a "$K/usr/local/." $M/@local/; cp -a "$K/var/log/." $M/@log/; mkdir -p $M/@cache/apt/archives/partial
[ "${WITHOUT_APPS:-0}" = 1 ] || cp -a "$K/var/lib/flatpak/." $M/@flatpak/
r=$(blkid -s UUID -o value "$R") s=$(blkid -s UUID -o value "$S") e=$(blkid -s UUID -o value "$E")
# The bootloader picks which system version is mounted, it must not be here
cat >"$T/etc/fstab" <<F
UUID=$r /home btrfs subvol=@home,noatime,compress=zstd:1 0 0
UUID=$r /root btrfs subvol=@root,noatime 0 0
UUID=$r /usr/local btrfs subvol=@local,noatime 0 0
UUID=$r /var/log btrfs subvol=@log,noatime,compress=zstd:1 0 0
UUID=$r /var/cache btrfs subvol=@cache,noatime,compress=zstd:1 0 0
UUID=$r /var/lib/flatpak btrfs subvol=@flatpak,noatime,compress=zstd:1 0 0
UUID=$s /boot/version ext4 noatime 0 2
UUID=$e /boot/efi vfat umask=0077,nofail 0 2
F
mkdir -p "$T/boot/version" "$T/boot/efi"; mount "$S" "$T/boot/version"; mkdir -p "$T"/boot/version/{grub,1}
[ -z "${EXTRA_SCRIPT:-}" ] || bash "$EXTRA_SCRIPT" "$T" $M
core=$(ls "$T/lib/modules" | grep '^[0-9]' | sort -V | tail -1)
unshare -m --propagation private sh -ec 'mount -t proc proc "$1/proc"; mount -t sysfs -o ro sysfs "$1/sys"; mount --bind /dev "$1/dev"
    exec chroot "$1" dracut --force --no-hostonly --add btrfs --omit "nfs iscsi multipath lvm mdraid" --zstd "/boot/initrd.img-$2" "$2"' - "$T" "$core" >/var/tmp/leven-disk-dracut.txt 2>&1
cp "$T/boot/vmlinuz-$core" "$T/boot/version/1/vmlinuz"; cp "$T/boot/initrd.img-$core" "$T/boot/version/1/initrd"; echo "First version" >"$T/boot/version/1/label"
cp "$here/../../updates/grub.cfg" "$T/boot/version/grub/"; grub-editenv "$T/boot/version/grub/grubenv" create; grub-editenv "$T/boot/version/grub/grubenv" set good=1 latest=1 ${EXTRA:+"extra=$EXTRA"}
printf 'menuentry "First version" --id v1 {\n    linux /1/vmlinuz root=UUID=%s rootflags=subvol=version/1,noatime rw leven.version=1 rd.shell=0 rd.emergency=reboot panic=10 quiet splash loglevel=3 $extra\n    initrd /1/initrd\n}\nset fallback=0\n' "$r" >"$T/boot/version/grub/version.cfg"
mkdir -p $M/efi; mount "$E" $M/efi; mkdir -p $M/efi/EFI/{BOOT,ubuntu}
cp "$B/usr/lib/shim/shimx64.efi.signed.latest" $M/efi/EFI/BOOT/BOOTX64.EFI; cp "$B/usr/lib/shim/mmx64.efi" $M/efi/EFI/BOOT/; cp "$B/usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed" $M/efi/EFI/BOOT/grubx64.efi
printf 'search --no-floppy --fs-uuid --set=root %s\nconfigfile ($root)/grub/grub.cfg\n' "$s" >$M/efi/EFI/ubuntu/grub.cfg
sync; umount -R $M/efi; rmdir $M/efi; umount -R $M; du -h "$V"
