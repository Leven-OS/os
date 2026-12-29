#!/bin/bash
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Phone link in the built image with real network protection; the phone is a second network
set -u
here=$(cd "$(dirname "$0")" && pwd); D=$(mktemp -d); cp "$3" "$D/phone"
cat > "$D/t.sh" <<'U'
cd /tmp; python3 -c "import urllib.request as u; u.urlretrieve(\"http://10.0.2.2:18473/phone\", \"phone\")"; chmod +x phone; R=org.levenos.Devices
o() { if [ "$1" = 0 ]; then echo "OK    $2"; else echo "FAIL $2"; fi; }
u() { sudo -u leven env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "$@"; }
phone() { HOME=/tmp/t ip netns exec phone timeout 25 ./phone /tmp/t "$@"; }
ports() { firewall-cmd --zone=public --list-ports; }; searching() { firewall-cmd -q --zone=public --query-service=mdns; }
mkdir -p t; ip netns add phone; ip link add zv1 type veth peer name zv2 netns phone; nmcli device set zv1 managed no
ip addr add 10.77.0.1/24 dev zv1; ip link set zv1 up; ip -n phone addr add 10.77.0.2/24 dev zv2; ip -n phone link set zv2 up; ip -n phone link set lo up; ip -n phone route add default via 10.77.0.1
# Network discovery uses only the default route interface
ip route add default via 10.77.0.2 dev zv1 metric 1
! searching && [ -z "$(ports)" ]; o $? "without a phone nothing is open in the protection"
! systemctl --user -M leven@ is-active -q leven-devices; o $? "and the service is not running"
CODE=$(u busctl --user --json=short call $R /Devices $R code | python3 -c 'import json,sys;print(json.loads(json.load(sys.stdin)["data"][0])["text"])'); sleep 4; echo "ports: $(ports)"
systemctl --user -M leven@ is-active -q leven-devices; o $? "systemd watches the service"
phone pair "$CODE"; o $? "the phone gets through the protection and connects"
head -c 3000000 /dev/urandom > photo.jpg; phone file photo.jpg; cmp photo.jpg /home/leven/Downloads/photo.jpg; o $? "the photo arrives in Downloads"
searching; o $? "discovery on the network is allowed while the phone is on"
systemctl --user -M leven@ kill -s KILL leven-devices; for _ in 1 2 3; do sleep 5; phone text ahoj && break; done; o $? "after a crash the service comes back and the port is open again"
# Wi-Fi often connects only after login
E=$(ls -d /sys/class/net/*/device | head -1 | cut -d/ -f5); p() { systemctl --user -M leven@ show -P MainPID leven-devices; }
nmcli device disconnect "$E" >/dev/null; systemctl --user -M leven@ kill -s KILL leven-devices; sleep 5; P1=$(p); nmcli device connect "$E" >/dev/null; sleep 8; P2=$(p)
[ "$P1" -gt 0 ] && [ "$P2" -gt 0 ] && [ "$P1" != "$P2" ]; o $? "after connecting a network the service starts searching on it"
u busctl --user call $R /Devices $R turn_on b false >/dev/null; sleep 5; echo "ports: $(ports)"; ! searching && [ -z "$(ports)" ]; o $? "after turning it off the port closes"
[ -z "$(firewall-cmd --permanent --zone=public --list-ports)" ] && ! firewall-cmd -q --permanent --zone=public --query-service=mdns; o $? "nothing was written to the permanent settings"
echo END-PHONE
U
(cd "$D" && exec python3 -m http.server 18473 --bind 127.0.0.1 >/dev/null 2>&1) & W=$!
trap 'kill $W; rm -rf "$D"' EXIT
timeout 280 python3 "$here/machine.py" "$1" "$2" wait=4 key_cap=down key_cap=ret "line=computer login:" wait=12 text=leven key_cap=ret wait=35 \
  "command=python3 -c 'import urllib.request as u; u.urlretrieve(\"http://10.0.2.2:18473/t.sh\", \"/tmp/t.sh\")'; bash /tmp/t.sh" wait=125 screenshot=phone "command=systemctl poweroff" wait=10 2>&1 | tr -d '\000\r' | grep -aE "^(OK|ERROR|ports|Error|END)"
