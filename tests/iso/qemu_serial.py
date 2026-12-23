#!/usr/bin/env python3
"""Boot the Bass ISO in QEMU (OVMF) and drive it over the serial console.

Standard library only (expect-style, no pexpect). Called by tests/iso/smoke.sh.

  live     boot the ISO, log in as root on ttyS0, require NAME="Bass" in
           /etc/os-release and "Bass 1.5" from `bass version`.
  install  best effort: boot the ISO with a blank 64 GB disk, replay the
           Calamares job sequence with install-replay.sh (Calamares itself
           has no unattended mode), reboot from the disk, require at least
           one snapper snapshot and the ntsync module.
"""
import argparse
import base64
import os
import re
import select
import shutil
import subprocess
import sys
import time

# CSI and charset escapes, plus OSC strings (systemd >= 258 wraps every
# command in OSC 3008 context markers, ended by ESC \ or BEL)
ANSI = re.compile(rb"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b\[[0-9;?]*[A-Za-z]|\x1b[()][A-Z0-9]|\r")


class Timeout(Exception):
    pass


class VM:
    def __init__(self, cmd, log_path):
        print("+ " + " ".join(cmd), flush=True)
        self.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, bufsize=0)
        self.buf = b""
        self.log = open(log_path, "ab")
        self.n = 0

    def _read(self, timeout):
        r, _, _ = select.select([self.p.stdout], [], [], timeout)
        if not r:
            return
        data = os.read(self.p.stdout.fileno(), 65536)
        if not data:
            raise EOFError("QEMU exited (code %s)" % self.p.poll())
        self.buf += data
        self.log.write(data)
        self.log.flush()
        sys.stdout.write(ANSI.sub(b"", data).decode("utf-8", "replace"))
        sys.stdout.flush()

    def expect(self, pattern, timeout):
        rx = re.compile(pattern)
        deadline = time.monotonic() + timeout
        while True:
            m = rx.search(self.buf)
            if m:
                before = self.buf[:m.start()]
                self.buf = self.buf[m.end():]
                return m, before
            left = deadline - time.monotonic()
            if left <= 0:
                raise Timeout("no match for %r within %ss" % (pattern, timeout))
            self._read(min(left, 1.0))

    def send(self, text):
        data = text.encode()
        # small chunks: the emulated UART has a 16-byte FIFO
        for i in range(0, len(data), 32):
            self.p.stdin.write(data[i:i + 32])
            self.p.stdin.flush()
            time.sleep(0.02)

    def run(self, cmd, timeout=120):
        """Run a shell command; return (exit code, output)."""
        self.n += 1
        tag = "BASSRC%d" % self.n
        # the quotes keep the echoed command line from matching the marker
        self.send("%s; echo %s''%s=$?\n" % (cmd, tag[:4], tag[4:]))
        m, before = self.expect(re.escape(tag.encode()) + rb"=(\d+)", timeout)
        out = ANSI.sub(b"", before).decode("utf-8", "replace")
        return int(m.group(1)), out

    def login(self, user, password, timeout):
        self.expect(rb"login: ", timeout)
        time.sleep(2)
        self.send(user + "\n")
        m, _ = self.expect(rb"(Password: |# |\$ )", 60)
        if m.group(1) == b"Password: ":
            self.send(password + "\n")
            self.expect(rb"(# |\$ )", 60)
        # quiet the kernel on this console, plain prompt
        self.run("dmesg -n 1; export TERM=dumb; stty cols 200", 30)

    def poweroff(self, timeout=90):
        try:
            self.send("systemctl poweroff\n")
            self.p.wait(timeout)
        except Exception:
            pass
        if self.p.poll() is None:
            self.p.kill()
            self.p.wait()
        self.log.close()


def qemu_cmd(a, vars_copy, cdrom=None, disk=None):
    cpu = "host" if a.accel == "kvm" else "max"
    cmd = ["qemu-system-x86_64", "-machine", "q35,accel=%s" % a.accel, "-cpu", cpu,
           "-smp", "4", "-m", str(a.memory),
           "-drive", "if=pflash,format=raw,readonly=on,file=%s" % a.code,
           "-drive", "if=pflash,format=raw,file=%s" % vars_copy,
           "-netdev", "user,id=n0", "-device", "virtio-net-pci,netdev=n0",
           "-display", "none", "-vga", "std", "-serial", "stdio", "-monitor", "none",
           "-no-reboot"]
    if cdrom:
        cmd += ["-drive", "file=%s,media=cdrom,readonly=on,if=none,id=cd0" % cdrom,
                "-device", "ide-cd,drive=cd0,bootindex=0"]
    if disk:
        cmd += ["-drive", "file=%s,if=virtio,format=qcow2" % disk]
    return cmd


def check(cond, msg, failures):
    print("\n%s %s" % ("PASS" if cond else "FAIL", msg), flush=True)
    if not cond:
        failures.append(msg)


def live(a):
    failures = []
    vars_copy = os.path.join(a.logdir, "live-vars.fd")
    shutil.copyfile(a.vars, vars_copy)
    vm = VM(qemu_cmd(a, vars_copy, cdrom=a.iso), os.path.join(a.logdir, "live-serial.log"))
    try:
        vm.login("root", "", a.boot_timeout)
        rc, out = vm.run("cat /etc/os-release")
        check(rc == 0 and re.search(r'^NAME="Bass"$', out, re.M) is not None, 'os-release has NAME="Bass"', failures)
        rc, out = vm.run("bass version")
        check(rc == 0 and "Bass 1.5" in out, 'bass version prints "Bass 1.5"', failures)
        # the installer must be able to start: no library it links is missing
        rc, out = vm.run("ldd /usr/bin/calamares")
        missing = [l.strip() for l in out.splitlines() if "not found" in l]
        for l in missing:
            print("  " + l)
        check(rc == 0 and "=>" in out and not missing, "installer (Calamares) finds all its libraries", failures)
        # information only (not pass/fail): helps when the hardware test differs
        for info in ("uname -r", "systemctl is-system-running --wait", "systemctl --failed --no-legend",
                     "flatpak list --app --columns=application", "lsmod | grep -w ntsync",
                     "ls /opt/bass-offline", "systemctl is-enabled display-manager.service"):
            vm.run(info, 300)
    except (Timeout, EOFError) as e:
        failures.append(str(e))
    finally:
        vm.poweroff()
    return failures


def install(a):
    failures = []
    disk = os.path.join(a.logdir, "disk.qcow2")
    subprocess.run(["qemu-img", "create", "-f", "qcow2", disk, "64G"], check=True)
    vars_copy = os.path.join(a.logdir, "install-vars.fd")
    shutil.copyfile(a.vars, vars_copy)
    with open(a.replay, "rb") as f:
        payload = base64.encodebytes(f.read()).decode()

    vm = VM(qemu_cmd(a, vars_copy, cdrom=a.iso, disk=disk), os.path.join(a.logdir, "install-serial.log"))
    try:
        vm.login("root", "", a.boot_timeout)
        vm.run("rm -f /tmp/r.b64")
        for line in payload.splitlines():
            vm.run("echo %s >>/tmp/r.b64" % line, 30)
        vm.run("base64 -d /tmp/r.b64 >/tmp/install-replay.sh && chmod +x /tmp/install-replay.sh")
        rc, out = vm.run("/tmp/install-replay.sh /dev/vda >/tmp/replay.log 2>&1; r=$?; tail -n 80 /tmp/replay.log; test $r -eq 0", 3600)
        check(rc == 0, "scripted install (Calamares job replay) finished", failures)
    except (Timeout, EOFError) as e:
        failures.append(str(e))
    finally:
        vm.poweroff()
    if failures:
        return failures

    vm = VM(qemu_cmd(a, vars_copy, disk=disk), os.path.join(a.logdir, "installed-serial.log"))
    try:
        vm.login("root", "bass-test", a.boot_timeout)
        rc, out = vm.run("cat /etc/os-release")
        check(re.search(r'^NAME="Bass"$', out, re.M) is not None, "installed system is Bass", failures)
        rc, out = vm.run("snapper --no-dbus -c root list --columns number,description")
        nums = [int(x) for x in re.findall(r"^\s*(\d+)\s*[|│]", out, re.M) if int(x) > 0]
        check(rc == 0 and len(nums) >= 1, "snapper list shows at least one snapshot", failures)
        rc, out = vm.run("lsmod | grep -w ntsync")
        check(rc == 0, "ntsync module is loaded", failures)
        for info in ("cat /proc/cmdline", "systemctl --failed --no-legend", "findmnt -no SOURCE,OPTIONS /"):
            vm.run(info)
    except (Timeout, EOFError) as e:
        failures.append(str(e))
    finally:
        vm.poweroff()
    return failures


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["live", "install"])
    ap.add_argument("--iso", required=True)
    ap.add_argument("--code", required=True)
    ap.add_argument("--vars", required=True)
    ap.add_argument("--accel", default="kvm")
    ap.add_argument("--memory", type=int, default=6144)
    ap.add_argument("--logdir", required=True)
    ap.add_argument("--replay")
    ap.add_argument("--boot-timeout", type=int, default=900)
    a = ap.parse_args()
    os.makedirs(a.logdir, exist_ok=True)
    failures = live(a) if a.mode == "live" else install(a)
    if failures:
        print("\nSMOKE %s FAILED:\n  %s" % (a.mode, "\n  ".join(failures)), flush=True)
        return 1
    print("\nSMOKE %s PASSED" % a.mode, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
