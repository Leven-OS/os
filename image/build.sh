#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the test live image from a fixed-date Ubuntu archive: build.sh <debs> <iso>, as root
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) deb=$(cd "$1" && pwd) iso=$(realpath -m "$2")
W=${WORK:-/var/tmp/leven-image} K=$W/root dayDate=${DAY_DATE:-$(cat "$here/day-date.txt")}
exec 2>&1
grep -q " $W" /proc/mounts && { echo "Something is mounted in $W, quitting"; exit 1; }
# Mounts of the build live in their own namespace and vanish with it
[ -n "${LEVEN_NS:-}" ] || LEVEN_NS=1 exec unshare -m --propagation private bash "$0" "$@"
M=${DOWNLOADS:-/var/tmp/leven-image-downloads}; mkdir -p "$M" "$(dirname "$iso")"
# RESUME=1 keeps the finished root and rebuilds only the image
S=$W/base U=$W/upper new=1
if [ "${RESUME:-0}" = 1 ] && { [ -d "$K/etc" ] || [ -d "$U/etc" ]; }; then new=0; fi
[ $new = 0 ] || rm -rf "$K" "$U" "$W/work"
rm -rf "$W/archive" "$W/iso" "$iso"; mkdir -p "$W/archive" "$W/iso/LiveOS" "$W/iso/boot/grub"
cp "$deb"/*.deb "$W/archive/"; (cd "$W/archive" && dpkg-scanpackages -m . >Packages 2>/dev/null)
list=$(grep -v '^#' "$here/packages.txt" | grep . | while read -r name; do
    case $name in
        '?'*) ! ls "$deb/${name#?}"_*.deb >/dev/null 2>&1 || echo "${name#?}" ;;
        *) echo "$name" ;;
    esac
done | paste -sd,)
A=https://snapshot.ubuntu.com/ubuntu/$dayDate
{ for s in resolute resolute-updates resolute-security; do echo "deb $A $s main universe restricted"; done
  echo "deb [trusted=yes] copy:$W/archive ./"; } >"$W/sources"
# /proc, /sys and /dev exist only for the one command, the host is untouched
inside() { unshare -m --propagation private sh -ec 'mount -t proc proc "$0/proc"; mount -t sysfs -o ro sysfs "$0/sys"; mount --bind /dev "$0/dev"; exec "$@"' "$K" "$@"; }
# update-initramfs is off during install, NVIDIA would run it for the host kernel and fail
off='chroot "$1" dpkg-divert --quiet --local --rename --divert /usr/sbin/update-initramfs.permissions --add /usr/sbin/update-initramfs; ln -sf /bin/true "$1/usr/sbin/update-initramfs"'
on='rm "$1/usr/sbin/update-initramfs"; chroot "$1" dpkg-divert --quiet --local --rename --remove /usr/sbin/update-initramfs'
# What a package installs, without build times
contents() { { dpkg-deb --ctrl-tarfile "$1" | tar -xO; dpkg-deb -c "$1" | awk '{print $1, $3, $6, $7, $8}'; } | sha256sum | cut -c1-64; }
# The installed root before setup is kept: while the Ubuntu packages stay the same, only our changed ones are installed over it
key=$({ echo "$dayDate $list"; for f in "$W"/archive/*.deb; do dpkg-deb -f "$f" Package Pre-Depends Depends Conflicts Breaks Replaces Provides; done | sed -E 's/(leven-[a-z-]+) \([^)]*\)/\1/g'; } | sha256sum | cut -d' ' -f1)
fresh=0
if [ $new = 1 ] && { [ "${NEW_BASE:-0}" = 1 ] || [ "$(cat "$S.key" 2>/dev/null)" != "$key" ]; }; then
    fresh=1; rm -rf "$S" "$S.key"
    mmdebstrap --mode=root --variant=required --components=main,universe,restricted --include="$list" \
        --aptopt='Acquire::Check-Valid-Until "false"' --aptopt='Acquire::Retries "5"' \
        --skip=download/empty,essential/unlink --setup-hook='mkdir -p "$1/var/cache/apt/archives"; cp -al '"$M"'/*.deb "$1/var/cache/apt/archives/" 2>/dev/null || true' \
        --customize-hook='cp -al --update=none "$1"/var/cache/apt/archives/*.deb '"$M"'/; rm -f "$1"/var/cache/apt/archives/*.deb' \
        --essential-hook="$off" --customize-hook="$on" \
        --dpkgopt='path-exclude=/usr/share/man/*' --dpkgopt='path-exclude=/usr/share/doc/*' --dpkgopt='path-include=/usr/share/doc/*/copyright' \
        resolute "$S" - <"$W/sources"
    for f in "$W"/archive/*.deb; do echo "$(dpkg-deb -f "$f" Package) $(contents "$f")"; done >"$S.ours"
    echo "$key" >"$S.key"
fi
# Changes go to a layer over the kept root; COPY_ROOT=1 makes a plain folder for disk.sh instead
mkdir -p "$K"
if [ "${COPY_ROOT:-0}" = 1 ]; then [ -d "$K/etc" ] || cp -a "$S/." "$K/"
else mkdir -p "$U" "$W/work"; mount -t overlay overlay -o "lowerdir=$S,upperdir=$U,workdir=$W/work" "$K"; fi
if [ $new = 1 ] && [ $fresh = 0 ]; then
    echo "Ubuntu part reused, installing our changed packages"
    mkdir "$K/tmp/debs"
    for f in "$W"/archive/*.deb; do
        p=$(dpkg-deb -f "$f" Package)
        ! grep -qx "$p $(contents "$f")" "$S.ours" && chroot "$K" dpkg-query -W "$p" >/dev/null 2>&1 || continue
        echo "  $p"; cp "$f" "$K/tmp/debs/"
    done
    if ls "$K"/tmp/debs/*.deb >/dev/null 2>&1; then
        sh -ec "$off" - "$K"
        inside chroot "$K" /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive sh -c 'dpkg -i /tmp/debs/*.deb >/tmp/debs/log || { tail -20 /tmp/debs/log; exit 1; }'
        sh -ec "$on" - "$K"
    fi
    rm -rf "$K/tmp/debs"
fi
[ $new = 0 ] || DEBIAN_FRONTEND=noninteractive inside bash "$here/apply.sh" "$K"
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
if [ "${COPY_ROOT:-0}" = 1 ]; then rm -rf "$K/var/lib/flatpak"; cp -al "$F" "$K/var/lib/flatpak"; rm -f "$K/var/lib/flatpak/done"
else mkdir -p "$K/var/lib/flatpak"; mount --bind "$F" "$K/var/lib/flatpak"; mount -o remount,bind,ro "$K/var/lib/flatpak"; fi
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
mksquashfs "$K" "$W/iso/LiveOS/squashfs.img" -comp zstd -Xcompression-level "${DEGREE:-6}" -b 1M -processors "${CORES:-6}" -no-progress -quiet -e var/lib/flatpak/done
cat >"$W/iso/boot/grub/grub.cfg" <<'G'
set timeout=3
set default=0
insmod all_video
# redirect_dir: without it Flatpak apps cannot update in the live image
menuentry "Leven OS" {
    linux /boot/vmlinuz root=live:CDLABEL=LEVEN rd.live.image leven.isLive=1 rd.overlay overlay.redirect_dir=on systemd.gpt_auto=0 systemd.swap=0 quiet loglevel=3 panic=10
    initrd /boot/initrd
}
menuentry "Leven OS (log to serial port)" {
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
du -sh "$W/iso/LiveOS/squashfs.img" "$iso"
