#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Setup inside the image, called by build.sh; $1 is the image root
set -e
K=$1; v() { chroot "$K" /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 "$@"; }
echo computer >"$K/etc/hostname"; printf '127.0.0.1 localhost\n127.0.1.1 computer\n::1 localhost\n' >"$K/etc/hosts"
sed -i 's/^# *\(cs_CZ.UTF-8\|en_US.UTF-8\) /\1 /' "$K/etc/locale.gen"; v locale-gen >/dev/null; echo LANG=en_US.UTF-8 >"$K/etc/locale.conf"; ln -sf ../locale.conf "$K/etc/default/locale"
ln -sf /usr/share/zoneinfo/Etc/UTC "$K/etc/localtime"
printf 'XKBMODEL="pc105"\nXKBLAYOUT="us"\nXKBVARIANT=""\nXKBOPTIONS=""\nBACKSPACE="guess"\n' >"$K/etc/default/keyboard"
# Account of the live system only; the installer removes it and creates real ones
v useradd -m -s /bin/bash -c "Live session user" -G sudo,video,render,audio leven; echo leven:leven | v chpasswd
# Otherwise Ubuntu does not let NetworkManager manage the cable
mkdir -p "$K/etc/NetworkManager/conf.d"; touch "$K/etc/NetworkManager/conf.d/10-globally-managed-devices.conf"
v /usr/lib/x86_64-linux-gnu/libexec/leven-greeter-apply turn_on
v systemctl set-default graphical.target >/dev/null 2>&1; v systemctl enable NetworkManager bluetooth firewalld >/dev/null 2>&1 || true
# Live system only (leven.isLive): internal disks are locked read-only and hidden, USB works
cat >"$K/etc/udev/rules.d/05-isLive-drives.rules" <<'P'
ACTION=="remove", GOTO="end"
SUBSYSTEM!="block", GOTO="end"
KERNEL!="nvme*|sd*|mmcblk*|vd*", GOTO="end"
IMPORT{cmdline}="leven.isLive"
ENV{leven.isLive}!="1", GOTO="end"
DEVPATH=="*/usb*", GOTO="end"
ENV{UDISKS_IGNORE}="1", ENV{UDISKS_AUTO}="0", RUN+="/bin/sh -c 'c=$$(cat /run/leven-installer/goal 2>/dev/null); case $devpath/ in */$${c:-nothing}/*) ;; *) /usr/sbin/blockdev --setro $devnode;; esac'"
LABEL="end"
P
# Again after content detection, also hiding the USB stick's own partitions
cat >"$K/etc/udev/rules.d/90-isLive-minimizeButton.rules" <<'P'
SUBSYSTEM!="block", GOTO="end"
IMPORT{cmdline}="leven.isLive"
ENV{leven.isLive}!="1", GOTO="end"
KERNEL=="nvme*|sd*|mmcblk*|vd*", DEVPATH!="*/usb*", ENV{UDISKS_IGNORE}="1"
ENV{ID_FS_LABEL}=="LEVEN*", ENV{UDISKS_IGNORE}="1"
LABEL="end"
P
# Open NVIDIA driver supports series 16 and newer; if it takes no card, nouveau loads
cat >"$K/usr/local/sbin/leven-graphics" <<'P'
#!/bin/sh
for k in /sys/bus/pci/devices/*; do
    case $(cat "$k/class") in 0x03*) ;; *) continue;; esac
    [ "$(cat "$k/vendor")" = 0x10de ] || continue
    modprobe nvidia-drm 2>/dev/null; udevadm settle -t 5
    [ -e "$k/driver" ] && [ -d "$k/drm" ] && continue
    echo "Card $k: the NVIDIA driver did not take it, trying nouveau"; modprobe -r nvidia-drm nvidia-modeset nvidia-uvm nvidia 2>/dev/null; modprobe nouveau
done
exit 0
P
printf '[Unit]\nDescription=Graphics card driver\nBefore=display-manager.service greetd.service\nAfter=systemd-udev-settle.service systemd-modules-load.service\n[Service]\nType=oneshot\nExecStart=/usr/local/sbin/leven-graphics\nTimeoutStartSec=25\n[Install]\nWantedBy=graphical.target\n' >"$K/etc/systemd/system/leven-graphics.service"
printf 'options nvidia-drm modeset=1 fbdev=1\n' >"$K/etc/modprobe.d/leven-nvidia.conf"
# Test log on the LEVEN-LOG partition, readable in Windows; live system only
cat >"$K/usr/local/sbin/leven-record" <<'P'
#!/bin/bash
D=/run/leven-record; mkdir -p $D; mount -t vfat -o rw,flush,noexec,nosuid,nodev /dev/disk/by-label/LEVEN-LOG $D || exit 0
C=$D/$(date +%d-%H%M%S); mkdir -p "$C"
status() {
    { lspci -nnk | grep -A3 -E "VGA|Display|3D|Audio|Network|Ethernet"; echo; free -m; echo
      for k in /sys/class/drm/card*-*; do echo "$(basename "$k"): $(cat "$k/status") $(cat "$k/enabled") $(head -1 "$k/modes") ($(wc -l <"$k/modes") rozlišení)"; done
      cat /sys/module/nvidia/version 2>/dev/null; } >"$C/computer.txt" 2>&1
    for u in /run/user/[1-9]*; do n=$(id -nu "${u##*/}" 2>/dev/null) || continue
        for w in "$u"/wayland-[0-9]; do [ -S "$w" ] && timeout 10 sudo -u "$n" env XDG_RUNTIME_DIR="$u" WAYLAND_DISPLAY="${w##*/}" DBUS_SESSION_BUS_ADDRESS="unix:path=$u/bus" sh -c 'kscreen-doctor -o; qdbus6 org.kde.KWin /KWin supportInformation' >"$C/screens.txt" 2>&1; done
    done
    coredumpctl --no-pager list >"$C/crashes.txt" 2>&1; coredumpctl --no-pager info >>"$C/crashes.txt" 2>&1
    journalctl -b --no-pager -o short-precise | tail -c 12M >"$C/record.txt"; sync -f "$D"
}
trap 'status; umount $D; exit 0' TERM
sleep 20 & wait $!; while :; do status; sleep 60 & wait $!; done
P
printf '[Unit]\nDescription=Test log to the flash drive\nConditionKernelCommandLine=leven.isLive\nAfter=local-fs.target\n[Service]\nExecStart=/usr/local/sbin/leven-record\nTimeoutStopSec=20\nNice=10\nIOSchedulingClass=idle\n[Install]\nWantedBy=multi-user.target\n' >"$K/etc/systemd/system/leven-record.service"
chmod +x "$K"/usr/local/sbin/leven-*; v systemctl enable leven-graphics leven-record >/dev/null 2>&1
# Live system only: start with the install-or-try screen instead of the login screen,
# and as on Ubuntu and Fedora the live user needs no password anywhere and the screen does not lock.
# Written at boot, so the installed system, copied from the image, never gets it
cat >"$K/usr/local/sbin/leven-setup-enable" <<'P'
#!/bin/sh
passwd -dq leven
echo 'leven ALL=(ALL:ALL) NOPASSWD: ALL' >/etc/sudoers.d/leven-live; chmod 440 /etc/sudoers.d/leven-live
mkdir -p /etc/polkit-1/rules.d
echo 'polkit.addRule(function(action, subject) { if (subject.user == "leven" && subject.local && subject.active) return polkit.Result.YES; });' >/etc/polkit-1/rules.d/49-leven-live.rules
chmod 644 /etc/polkit-1/rules.d/49-leven-live.rules
install -d -o leven -g leven /home/leven/.config
printf '[Daemon]\nAutolock=false\nLockOnResume=false\n' >/home/leven/.config/kscreenlockerrc; chown leven:leven /home/leven/.config/kscreenlockerrc
grep -q '^\[initial_session\]' /etc/greetd/config.toml && exit 0
printf '\n[initial_session]\ncommand = "/usr/lib/leven-installer/leven-setup-session"\nuser = "leven"\n' >>/etc/greetd/config.toml
P
printf '[Unit]\nDescription=Install or try screen\nConditionKernelCommandLine=leven.isLive\nBefore=greetd.service display-manager.service\n[Service]\nType=oneshot\nExecStart=/usr/local/sbin/leven-setup-enable\n[Install]\nWantedBy=graphical.target\n' >"$K/etc/systemd/system/leven-setup.service"
chmod +x "$K/usr/local/sbin/leven-setup-enable"; v systemctl enable leven-setup >/dev/null 2>&1
# Compressed swap in memory; the live system turns all swap off with systemd.swap=0
printf '[zram0]\nzram-size = min(ram / 2, 4096)\ncompression-algorithm = zstd\n' >"$K/etc/systemd/zram-generator.conf"
# Windows keeps local time in the hardware clock, so do the same
printf '0.0 0 0\n0\nLOCAL\n' >"$K/etc/adjtime"
find "$K/etc/apt/sources.list.d" -mindepth 1 ! -name leven.sources -delete; printf 'deb http://archive.ubuntu.com/ubuntu resolute main universe restricted\ndeb http://archive.ubuntu.com/ubuntu resolute-updates main universe restricted\ndeb http://security.ubuntu.com/ubuntu resolute-security main universe restricted\n' >"$K/etc/apt/sources.list"
printf 'Package: snapd\nPin: release *\nPin-Priority: -1\n' >"$K/etc/apt/preferences.d/without-snapu"
