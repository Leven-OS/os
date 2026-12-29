#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
"""Spustí image ve virtuálním stroji without windows a ovládá ho. Jako root v testovacím Linuxu:
    machine.py image.iso složka step…
Steps: wait=SECONDS  text=…  key_cap=ret|ctrl-alt-f2…  click=X,Y  relocate=X,Y  screenshot=NAME  line=text na sériové lince (čeká, až se objeví, nejvýš 180 s, čeká i na výpis startu)
       command=příkaz správce, onlyKind u druhé položky nabídky startup  turnOff. Výpis startu je ve složka/start.txt, příkazy ve listing.txt. Žádný disk machine nemá.
       line=2x:text čeká na druhý výskyt, stream vytrhne machine ze zásuvky a zase ho zapne
SYSTEM=1 bere image jako vnitřní disk qcow2 s nainstalovaným systémem: zapisuje na něj a smí restartovat (disk.sh). NAME=… dovolí víc strojů naráz.
SAFELY=1 zapne Secure Boot s klíči Microsoftu. DISK=file přidá vnitřní disk NVMe.
WITHOUT_FLASH=1 image vůbec nepřipojí a startuje se z DISKu, po restartu běží dál. VARS=file si pamatuje nastavení počítače (pořadí startup).
FLASH_DRIVE=1 připojí image jako flashku (pomalejší). Složka musí ležet v Linuxu, na disku Windows se machine při zápisu výpisu zasekne."""
import json, os, re, shutil, socket, subprocess, sys, time
iso, ven = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2]); os.makedirs(ven, exist_ok=True)
S, V = int(os.environ.get("BREADTH", 1920)), int(os.environ.get("TALLNESS", 1080)); D = "/run/leven-machine" + os.environ.get("NAME", ""); system = bool(os.environ.get("SYSTEM")); shutil.rmtree(D, ignore_errors=True); os.makedirs(D)
ms = ".ms" if os.environ.get("SAFELY") else ""; disk = os.environ.get("DISK")
memory = os.environ.get("VARS"); without = bool(os.environ.get("WITHOUT_FLASH")); shutil.copy(memory if memory and os.path.exists(memory) else f"/usr/share/OVMF/OVMF_VARS_4M{ms}.fd", D + "/vars.fd"); listing = ven + "/listing.txt"
q = subprocess.Popen(["qemu-system-x86_64", "-enable-kvm", "-cpu", "host", "-machine", "q35,smm=on" if ms else "q35", *(["-global", "driver=cfi.pflash01,property=secure,value=on"] if ms else []), "-rtc", "base=localtime", "-m", os.environ.get("MEMORY", "4096"), "-smp", "4", "-display", "none", *([] if system or without else ["-no-reboot"]),
    "-drive", "if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M" + ms + ".fd", "-drive", f"if=pflash,format=raw,file={D}/vars.fd",
    "-device", "qemu-xhci", "-device", "usb-tablet", *([] if without else ["-drive", f"file={iso},format=qcow2,if=none,id=f,cache=unsafe" if system else f"file={iso},format=raw,if=none,id=f,readonly=on", "-device", "usb-storage,drive=f,removable=on" if os.environ.get("FLASH_DRIVE") else "virtio-blk-pci,drive=f"]),
    *(["-drive", f"file={disk},format=raw,if=none,id=v,cache=unsafe,discard=unmap", "-device", "nvme,drive=v,serial=internal"] if disk else []), "-device", f"virtio-vga,xres={S},yres={V}", "-device", "virtio-net-pci,netdev=n", "-netdev", "user,id=n", "-audiodev", "none,id=z", "-device", "intel-hda", "-device", "hda-duplex,audiodev=z",
    "-qmp", f"unix:{D}/qmp,server,nowait", "-chardev", f"socket,id=s,path={D}/serial,server=on,wait=off,logfile={listing}", "-serial", f"file:{ven}/start.txt", "-serial", "chardev:s"], stderr=open(ven + "/qemu.txt", "w"))
def join(p):
    for _ in range(600):
        try: s = socket.socket(socket.AF_UNIX); s.connect(p); return s
        except OSError: time.sleep(.1)
    sys.exit("machine is not running: " + open(ven + "/qemu.txt").read())
try: serial = join(D + "/serial")
except SystemExit: q.kill(); raise
serial.setblocking(False); qs = join(D + "/qmp"); f = qs.makefile("rw")
def qmp(co, **a):
    f.write(json.dumps({"execute": co, "arguments": a}) + "\n"); f.flush()
    while True:
        o = json.loads(f.readline())
        if "return" in o or "error" in o: return o
f.readline(); qmp("qmp_capabilities")
def release():
    try:
        while serial.recv(65536): pass
    except BlockingIOError: pass
# The machine sends key positions; KEYBOARD=cz for a system with the Czech QWERTZ layout
CHARS = {**({"z": "y", "y": "z"} if os.environ.get("KEYBOARD") == "cz" else {}), " ": "spc", "-": "minus", ".": "dot", ",": "comma", "\n": "ret"}
def key_cap(k): qmp("send-key", keys=[{"type": "qcode", "data": x} for x in k.split("-")]); time.sleep(.06)
def spot(x, y): qmp("input-send-event", events=[{"type": "abs", "data": {"axis": a, "value": int(h * 32767 / m)}} for a, h, m in (("x", x, S), ("y", y, V))]); time.sleep(.15)
def cti(p): return re.sub(r"\x1b\[[0-9;?]*[a-zA-Z]", "", open(p, errors="replace").read()) if os.path.exists(p) else ""
def text(): return cti(listing)
t0 = time.time()
try:
    for k in sys.argv[3:]:
        co, _, h = k.partition("="); release()
        if q.poll() is not None: print("machine exited", q.returncode); break
        if co == "wait": 
            for _ in range(int(h)): time.sleep(1); release()
        elif co == "text": [key_cap(CHARS.get(z, z)) for z in h]
        elif co == "key_cap": key_cap(h)
        elif co in ("click", "relocate"):
            spot(*map(int, h.split(",")))
            if co == "click":
                for down in (True, False): qmp("input-send-event", events=[{"type": "btn", "data": {"button": "left", "down": down}}]); time.sleep(.08)
        elif co == "screenshot": qmp("screendump", filename=f"{ven}/{h}.png", format="png"); print("screenshot", h, round(time.time() - t0), "s")
        elif co == "line":
            how_many = re.match(r"(\d+)x:", h); h = h[how_many.end():] if how_many else h; how_many = int(how_many[1]) if how_many else 1
            for _ in range(int(os.environ.get("LIMIT", 180))):
                release(); m = len(re.findall(h, cti(ven + "/start.txt"))) >= how_many
                if m or q.poll() is not None: break
                time.sleep(1)
            print("OK   " if m else "ERROR", "na lince:", h, round(time.time() - t0), "s")
        elif co == "command":
            iconGlyph = f"END{time.time_ns()}"; z = len(text()); serial.setblocking(True); serial.sendall((" export PAGER=cat SYSTEMD_COLORS=0; " + h + f"; echo {iconGlyph[:5]}''{iconGlyph[5:]}\n").encode()); serial.setblocking(False)
            for _ in range(60):
                time.sleep(.5); release()
                if iconGlyph in text()[z:]: break
            print("$", h); print("\n".join(text()[z:].replace("\r", "").split("\n")[1:]).split(iconGlyph)[0].strip())
        elif co == "stream": qmp("system_reset"); print("power cut", round(time.time() - t0), "s")
        elif co == "turnOff": break
        sys.stdout.flush()
finally:
    q.terminate(); q.wait(20)
    if memory: shutil.copy(D + "/vars.fd", memory)
    shutil.rmtree(D, ignore_errors=True)
