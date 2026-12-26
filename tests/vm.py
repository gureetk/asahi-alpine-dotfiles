#!/usr/bin/env python3
"""Starts the drive that tests/usb.sh made in a virtual ARM machine and uses it like a person would:
it types the passphrase, logs in, looks at the desktop, runs the checks, then removes the trial.

Usage: tests/vm.py DRIVE DIRECTORY. Screenshots go to the directory, and to the output as base64.
"""

import base64
import os
import re
import socket
import subprocess
import sys
import threading
import time

drive, out = sys.argv[1:]
failed = 0


def step(text):
    print(f"\n######## {text}", flush=True)


def expect(text, good):
    global failed
    print(("OK      " if good else "FAILED  ") + text, flush=True)
    failed += not good


class Machine:
    def __init__(self):
        kvm = os.path.exists("/dev/kvm")
        sockets = [f"{out}/monitor", f"{out}/serial"]
        self.qemu = subprocess.Popen([
            "qemu-system-aarch64", "-M", "virt", "-m", "8G", "-smp", "4", "-display", "none",
            *(["-accel", "kvm", "-cpu", "host"] if kvm else ["-accel", "tcg,thread=multi", "-cpu", "cortex-a76"]),
            "-bios", "/usr/share/qemu-efi-aarch64/QEMU_EFI.fd",
            "-drive", f"file={drive},format=raw,if=virtio,cache=unsafe",
            "-drive", f"file={out}/internal.img,format=raw,if=none,id=internal",
            "-device", "nvme,drive=internal,serial=internal",
            "-device", "virtio-gpu-pci", "-device", "qemu-xhci", "-device", "usb-kbd", "-device", "usb-tablet",
            "-drive", f"file={out}/stick.img,format=raw,if=none,id=stick",
            "-device", "usb-storage,drive=stick,removable=on",
            "-nic", "none",
            "-monitor", f"unix:{sockets[0]},server=on,wait=off",
            "-serial", f"unix:{sockets[1]},server=on,wait=off",
        ])
        self.monitor, self.serial = (self.connect(s) for s in sockets)
        self.log = ""
        threading.Thread(target=self.read_serial, daemon=True).start()
        threading.Thread(target=lambda: [None for _ in iter(lambda: self.monitor.recv(4096), b"")], daemon=True).start()

    @staticmethod
    def connect(path):
        for _ in range(50):
            try:
                s = socket.socket(socket.AF_UNIX)
                s.connect(path)
                return s
            except OSError:
                time.sleep(0.2)
        sys.exit("The virtual machine did not start.")

    def read_serial(self):
        with open(f"{out}/serial.log", "w") as file:
            while data := self.serial.recv(4096):
                self.log += (text := data.decode(errors="replace"))
                file.write(text)
                file.flush()

    def wait(self, pattern, seconds, start=0):
        end = time.time() + seconds
        while time.time() < end:
            if found := re.search(pattern, self.log[start:]):
                return found
            time.sleep(0.5)
        return None

    def keys(self, *names):
        for name in names:
            self.monitor.sendall(f"sendkey {name} 80\n".encode())
            time.sleep(0.25)

    def type(self, text):
        names = {" ": "spc", ".": "dot", "/": "slash", "-": "minus", "\n": "ret", "|": "shift-backslash",
                 "~": "shift-grave_accent", ">": "shift-dot", "&": "shift-7"}
        self.keys(*(names.get(c, c) for c in text))

    def picture(self, name):
        path = f"{out}/{name}.png"
        self.monitor.sendall(f"screendump {path} -f png\n".encode())
        time.sleep(3)
        with open(path, "rb") as file:
            data = base64.b64encode(file.read()).decode()
        print(f"PICTURE {name} {data}", flush=True)

    def run(self, command, seconds=60):
        """Runs a command as root on the serial port and returns what it printed."""
        start = len(self.log)
        self.serial.sendall(f"echo BEGIN; {command}; echo END$?\n".encode())
        found = self.wait(r"\nBEGIN\r?\n((?:.|\n)*?)END\d+", seconds, start)
        return found.group(1).replace("\r", "").strip() if found else "(no answer)"

    def session(self, command, seconds=60):
        """Runs a command as the user who is logged in, inside the desktop's session."""
        names = "DBUS_SESSION_BUS_ADDRESS|XDG_RUNTIME_DIR|WAYLAND_DISPLAY"
        return self.run(f"""su trial -s /bin/sh -c 'export $(tr "\\0" "\\n" < /proc/$(pidof labbar)/environ | """
                        f"""grep -E "^({names})="); {command}'""", seconds)

    def memory(self, when):
        """Shows the memory in use, and what the services behind the file manager use of it."""
        print(when + ": " + self.run("sh /root/asahi-alpine-dotfiles/check.sh memory | head -n 1"))
        print(self.run("for p in $(pidof pcmanfm udisksd gvfsd gvfs-udisks2-volume-monitor gvfsd-trash gvfsd-metadata);"
                       " do echo $(cat /proc/$p/comm) $(grep -E '^(Pss|Private_Dirty):' /proc/$p/smaps_rollup); done"),
              flush=True)

    def poll(self, command, seconds):
        end = time.time() + seconds
        while time.time() < end:
            if self.run(f"{command} >/dev/null 2>&1 && echo yes") == "yes":
                return True
            time.sleep(3)
        return False

    def unlock(self, start):
        """Types the passphrase until the encrypted drive opens."""
        if not self.wait("Freeing unused kernel memory", 300, start):
            return False
        for _ in range(12):
            time.sleep(8)
            self.type("drivesecret\n")
            if self.wait(r"BTRFS info", 25, start):
                if not self.wait(r":~# ", 400, start):
                    return False
                # The shell first asks the terminal for its size, and loses what is typed until then.
                return any(self.run("true", 10) == "" for _ in range(20))
        return False


vm = Machine()

step("Starting the default entry")
menu = bool(vm.wait("Desktop trial", 120) and vm.wait("Alpine Linux", 5))
expect("the start menu offers both systems", menu)
opened = menu and vm.unlock(0)
expect("the drive opens with its passphrase", opened)
if not opened:
    vm.picture("stuck")
    print(vm.log[-6000:])
    sys.exit(1)
print(vm.run("hostname; rc-status -a"))
print(vm.run("grep earlyoom /var/log/messages | tail -n 5; timeout 3 earlyoom -r 0 -m 5 -s 50 2>&1 | head -n 12"))
expect("no service crashed", vm.run("rc-status -a | grep -c crashed") == "0")
expect("the trial is the default", vm.run("findmnt -nro FSROOT /") == "/@desktop")
expect("the login screen is there", vm.poll("pidof tuigreet", 120))
time.sleep(10)
vm.picture("login")

step("Logging in")
vm.type("trial\n")
time.sleep(8)
vm.type("usersecret\n")
started = vm.poll("pidof labbar", 240)
expect("the desktop starts", started)
if not started:
    vm.picture("stuck")
    print(vm.run("tail -n 40 /var/log/messages /home/trial/.local/state/labwc.log"))
    sys.exit(1)
time.sleep(40)
vm.picture("desktop")
print(vm.run("loginctl --no-pager list-sessions"))
expect("the memory in use was measured", vm.poll("test -s /home/trial/memory.txt", 400))
time.sleep(8)
vm.picture("memory")
print(vm.run("cat /home/trial/memory.txt"))
vm.memory("Two minutes after login")
expect("the memory settings are on", vm.run("cat /proc/sys/vm/min_free_kbytes") == "65536")
print(vm.run("cat /home/trial/.local/state/labwc.log"))

step("Running the checks in a terminal")
vm.keys("ctrl-ret")
expect("the user owns everything in the home folder", vm.run("find /home/trial ! -user trial | wc -l") == "0")
expect("Ctrl+Enter opens a terminal", vm.poll("pidof foot", 90))
time.sleep(15)
vm.type("cd asahi-alpine-dotfiles\n")
vm.type("./install.sh check | tee ~/check.txt\n")
vm.poll("grep -E 'failed|Everything' /home/trial/check.txt", 120)
time.sleep(5)
vm.picture("check")
print(vm.run("cat /home/trial/check.txt"))
vm.memory("Before the file manager")
expect("the service for USB sticks doesn't run yet", vm.run("pidof udisksd | wc -w") == "0")
vm.keys("ctrl-e")
expect("Ctrl+E opens the file manager", vm.poll("pidof pcmanfm", 90))
time.sleep(20)
vm.picture("files")
volumes = vm.session("gio mount -li")
print(volumes)
expect("the USB stick is listed", "STICK" in volumes)
expect("the internal disk and the rescue drive are hidden", not re.search("INTERNAL-|rescue", volumes, re.I))
print(vm.run("mount | grep -E 'nvme|/media'; blkid"))
expect("nothing is mounted by itself", vm.run("grep -cE 'nvme|/media' /proc/mounts") == "0")
print(vm.session("gio mount -d $(readlink -f /dev/disk/by-label/STICK)"))
expect("the USB stick can be opened", vm.run("grep -c /STICK /proc/mounts") == "1")
time.sleep(5)
vm.picture("stick")
vm.memory("With the file manager and a USB stick open")
vm.keys("ctrl-shift-q")
time.sleep(8)
expect("the file manager stops when its window closes", vm.run("pidof pcmanfm | wc -w") == "0")
vm.memory("After closing it")

print(vm.session("cd; mkdir docs out; echo hello > docs/a.txt; zip -qr papers.zip docs; xarchiver papers.zip >/dev/null 2>&1 &"))
time.sleep(15)
vm.picture("archive")
vm.keys("ctrl-shift-q")
print(vm.session("cd; xarchiver --extract-to $PWD/out $PWD/papers.zip"))
expect("archives can be unpacked", vm.run("find /home/trial/out -name a.txt | wc -l") == "1")
expect("Bash is the login shell", vm.run("pgrep -u trial -x bash | wc -l") != "0")

step("Testing the player, last because it is slow here")
vm.type("clear\n./install.sh check video | tee ~/video.txt\n")
vm.poll("grep 'pattern plays' /home/trial/video.txt", 300)
time.sleep(15)
vm.picture("playing")
vm.poll("grep -E '[0-9] failed|Everything' /home/trial/video.txt", 420)
print(vm.run("cat /home/trial/video.txt"))
print(vm.run("ls /home/trial/.cache/check-video; tail -n 25 /home/trial/.cache/check-video/pattern.log"))

step("Going back to the rescue system")
start = len(vm.log)
vm.run("reboot", 5)
expect("the start menu comes back", vm.wait("Desktop trial", 300, start))
start = len(vm.log)  # The old system's last prompt must not pass for the new one's.
vm.keys("up", "ret")
expect("the drive opens again", vm.unlock(start))
expect("the rescue system starts", vm.run("findmnt -nro FSROOT /") == "/@")
print(vm.run("sh /root/asahi-alpine-dotfiles/try-on-usb.sh clean", 120))
print(vm.run("btrfs subvolume list /; ls /boot/grub /tmp"))
expect("nothing of the trial is left", vm.run("btrfs subvolume list / | grep -c desktop") == "0"
       and vm.run("ls /boot/grub/custom.cfg 2>/dev/null | wc -l") == "0")
vm.run("poweroff", 5)
try:
    vm.qemu.wait(120)
except subprocess.TimeoutExpired:
    vm.qemu.kill()

step(f"{failed} failed" if failed else "Everything passed")
sys.exit(bool(failed))
