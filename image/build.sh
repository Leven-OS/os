#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the test live image from a fixed-date Ubuntu archive: build.sh <debs> <iso>, as root
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) deb=$(cd "$1" && pwd) iso=$(realpath -m "$2")
W=/var/tmp/leven-image K=$W/root dayDate=${DAY_DATE:-$(cat "$here/day-date.txt")}
exec 2>&1
grep -q " $W" /proc/mounts && { echo "Something is mounted in $W, quitting"; exit 1; }
M=/var/tmp/leven-image-downloads; mkdir -p "$M" "$(dirname "$iso")"
# RESUME=1 keeps the finished root and rebuilds only the image
[ "${RESUME:-0}" = 1 ] || rm -rf "$K"
rm -rf "$W/archive" "$W/iso" "$iso"; mkdir -p "$W/archive" "$W/iso/LiveOS" "$W/iso/boot/grub"
cp "$deb"/*.deb "$W/archive/"; (cd "$W/archive" && dpkg-scanpackages -m . >Packages 2>/dev/null)
list=$(grep -v '^#' "$here/packages.txt" | grep . | paste -sd,)
A=https://snapshot.ubuntu.com/ubuntu/$dayDate
{ for s in resolute resolute-updates resolute-security; do echo "deb $A $s main universe restricted"; done
  echo "deb [trusted=yes] copy:$W/archive ./"; } >"$W/sources"
# update-initramfs is off during install, NVIDIA would run it for the host kernel and fail
[ -d "$K" ] || mmdebstrap --mode=root --variant=required --components=main,universe,restricted --include="$list" \
    --aptopt='Acquire::Check-Valid-Until "false"' --aptopt='Acquire::Retries "5"' \
    --skip=download/empty,essential/unlink --setup-hook='mkdir -p "$1/var/cache/apt/archives"; cp -al '"$M"'/*.deb "$1/var/cache/apt/archives/" 2>/dev/null || true' \
    --customize-hook='cp -al --update=none "$1"/var/cache/apt/archives/*.deb '"$M"'/; rm -f "$1"/var/cache/apt/archives/*.deb' \
    --essential-hook='chroot "$1" dpkg-divert --quiet --local --rename --divert /usr/sbin/update-initramfs.permissions --add /usr/sbin/update-initramfs; ln -sf /bin/true "$1/usr/sbin/update-initramfs"' \
    --customize-hook='rm "$1/usr/sbin/update-initramfs"; chroot "$1" dpkg-divert --quiet --local --rename --remove /usr/sbin/update-initramfs' \
    --dpkgopt='path-exclude=/usr/share/man/*' --dpkgopt='path-exclude=/usr/share/doc/*' --dpkgopt='path-include=/usr/share/doc/*/copyright' \
    --customize-hook="bash $here/apply.sh \"\$1\"" resolute "$K" - <"$W/sources"
# Without it KWin renders on the CPU on NVIDIA and the screen stays black
[ -f "$K/usr/lib/x86_64-linux-gnu/gbm/nvidia-drm_gbm.so" ] || { echo "NVIDIA GBM library is missing in the image"; exit 1; }
# The fixed-date archive is old on purpose, the final system must check archive age
[ ! -f "$K/etc/apt/apt.conf.d/99mmdebstrap" ] || : >"$K/etc/apt/apt.conf.d/99mmdebstrap"
# Flathub apps: the first download is reused until NEW_APPS=1
F=/var/tmp/leven-image-apps; export FLATPAK_SYSTEM_DIR=$F
apps=$(grep -v '^#' "$here/apps.txt" | grep .)
if [ ! -f "$F/done" ] || [ "${NEW_APPS:-0}" = 1 ] || [ "$(cat "$F/done")" != "$apps" ]; then
    mkdir -p "$F"; rm -f "$F/done"; flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    flatpak config --system --set languages 'cs;en'
    flatpak install --system -y --noninteractive --or-update flathub $apps; flatpak uninstall --system -y --noninteractive --unused
    echo "$apps" >"$F/done"
fi
flatpak list --system --columns=application,branch,version,active >"${iso%.iso}.apps"; unset FLATPAK_SYSTEM_DIR
rm -rf "$K/var/lib/flatpak"; cp -al "$F" "$K/var/lib/flatpak"; rm -f "$K/var/lib/flatpak/done"
B=$M/bootloader
[ -f "$B/usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed" ] || { rm -rf "$B"; mkdir -p "$B"; (cd "$B" && apt-get download shim-signed grub-efi-amd64-signed && for d in *.deb; do dpkg-deb -x "$d" .; done); }
install -D -m644 "$B/usr/lib/shim/shimx64.efi.signed.latest" "$K/usr/lib/leven-installer/bootloader/shimx64.efi"
install -m644 "$B/usr/lib/shim/mmx64.efi" "$K/usr/lib/leven-installer/bootloader/mmx64.efi"; install -m644 "$B/usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed" "$K/usr/lib/leven-installer/bootloader/grubx64.efi"
# The NVIDIA package adds a "kernel" folder next to the kernels
core=$(ls "$K/lib/modules" | grep '^[0-9]' | sort -V | tail -1)
# Private mount namespace: /proc and /dev vanish at the end, the host is untouched
unshare -m --propagation private sh -ec 'mount -t proc proc "$1/proc"; mount -t sysfs -o ro sysfs "$1/sys"; mount --bind /dev "$1/dev"
    exec chroot "$1" dracut --force --no-hostonly --add dmsquash-live --omit "nfs iscsi multipath btrfs crypt lvm mdraid" --zstd --include /etc/udev/rules.d/05-isLive-drives.rules /etc/udev/rules.d/05-isLive-drives.rules --install /usr/sbin/blockdev /boot/isLive.img "$2"' - "$K" "$core" >"$W/dracut.txt" 2>&1 || true
[ -s "$K/boot/isLive.img" ] || { tail -20 "$W/dracut.txt"; exit 1; }
cp "$K/boot/vmlinuz-$core" "$W/iso/boot/vmlinuz"; mv "$K/boot/isLive.img" "$W/iso/boot/initrd"
rm -f "$K"/boot/initrd.img* "$K/etc/resolv.conf"; ln -s ../run/systemd/resolve/stub-resolv.conf "$K/etc/resolv.conf"
chroot "$K" dpkg-query -W -f '${Package} ${Version}\n' >"${iso%.iso}.packages"
mksquashfs "$K" "$W/iso/LiveOS/squashfs.img" -comp zstd -Xcompression-level "${DEGREE:-15}" -b 1M -processors "${CORES:-6}" -no-progress -quiet
cat >"$W/iso/boot/grub/grub.cfg" <<'G'
set timeout=3
set default=0
insmod all_video
# redirect_dir: without it Flatpak apps cannot update in the live image
menuentry "Vyzkouset" {
    linux /boot/vmlinuz root=live:CDLABEL=LEVEN rd.live.image leven.isLive=1 rd.overlay overlay.redirect_dir=on systemd.gpt_auto=0 systemd.swap=0 quiet loglevel=3 panic=10
    initrd /boot/initrd
}
menuentry "Vyzkouset s vypisem na seriovou linku" {
    linux /boot/vmlinuz root=live:CDLABEL=LEVEN rd.live.image leven.isLive=1 rd.overlay overlay.redirect_dir=on systemd.gpt_auto=0 systemd.swap=0 console=ttyS0,115200 console=tty1 systemd.debug_shell=ttyS1 panic=10
    initrd /boot/initrd
}
G
# Shim signed by Microsoft and GRUB by Ubuntu, so Secure Boot can stay on
E=$W/iso/EFI/BOOT; mkdir -p "$E" "$W/iso/.disk" "$W/iso/boot/grub/i386-pc"; echo "Leven" >"$W/iso/.disk/info"
cp "$B/usr/lib/shim/shimx64.efi.signed.latest" "$E/BOOTX64.EFI"; cp "$B/usr/lib/shim/mmx64.efi" "$E/mmx64.efi"; cp "$B/usr/lib/grub/x86_64-efi-signed/gcdx64.efi.signed" "$E/grubx64.efi"
rm -f "$W/efi.img"; truncate -s 12M "$W/efi.img"; mkfs.vfat -n LEVEN-EFI "$W/efi.img" >/dev/null; mcopy -s -i "$W/efi.img" "$W/iso/EFI" ::/
rm -f "$W/log.img"; truncate -s 64M "$W/log.img"; mkfs.vfat -n LEVEN-LOG "$W/log.img" >/dev/null
cp /usr/lib/grub/i386-pc/*.mod /usr/lib/grub/i386-pc/*.lst "$W/iso/boot/grub/i386-pc/"
grub-mkimage -O i386-pc-eltorito -p /boot/grub -o "$W/iso/boot/grub/i386-pc/eltorito.img" biosdisk iso9660 part_gpt part_msdos fat normal linux search search_label all_video
xorriso -as mkisofs -r -V LEVEN -iso-level 3 -o "$iso" --grub2-mbr /usr/lib/grub/i386-pc/boot_hybrid.img -partition_offset 16 --mbr-force-bootable \
    -append_partition 2 28732ac11ff8d211ba4b00a0c93ec93b "$W/efi.img" -append_partition 3 a2a0d0ebe5b9334487c068b6b72699c7 "$W/log.img" -appended_part_as_gpt -iso_mbr_part_type a2a0d0ebe5b9334487c068b6b72699c7 \
    -c boot/boot.cat -b boot/grub/i386-pc/eltorito.img -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
    -eltorito-alt-boot -e '--interval:appended_partition_2:::' -no-emul-boot "$W/iso" >"$W/grub.txt" 2>&1 || { tail -5 "$W/grub.txt"; exit 1; }
du -sh "$K" "$W/iso/LiveOS/squashfs.img" "$iso"
