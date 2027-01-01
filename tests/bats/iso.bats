load helpers
bats_require_minimum_version 1.5.0

# Structure checks of the archiso profile, the Calamares config, the CI job
# and the boot-test driver. The real build and QEMU boot run in CI only.

setup() {
  setup_bass_env
  ISO="$BASS_REPO_DIR/iso"
  CAL="$ISO/airootfs/etc/calamares"
  WF="$BASS_REPO_DIR/.github/workflows/packages.yml"
}
teardown() { teardown_bass_env; }

py() { python3 -I -c "$@"; }

@test "profiledef: name, label, UEFI systemd-boot, install_dir matches unpackfs" {
  # shellcheck disable=SC1091
  ( declare -A file_permissions=()
    . "$ISO/profiledef.sh"
    [ "$iso_name" = bass ] && [ "$iso_label" = BASS_1_6 ] && [ "$iso_version" = 1.6 ] &&
    [ "${bootmodes[*]}" = uefi.systemd-boot ] && [ "$install_dir" = arch ] )
  grep -q '"/run/archiso/bootmnt/arch/x86_64/airootfs.sfs"' "$CAL/modules/unpackfs-bass.conf"
  grep -q '"/run/archiso/bootmnt/arch/boot/x86_64/vmlinuz-linux-cachyos"' "$CAL/modules/unpackfs-bass.conf"
}

@test "Bass 1.6 everywhere: ISO file bass-1.6-x86_64.iso, boot menu, installer; no 1.5 left" {
  local f
  for f in "$BASS_REPO_DIR/build-iso.sh" "$BASS_REPO_DIR/scripts/ci-iso-job.sh" "$WF" "$ISO/README.md" \
    "$ISO/profiledef.sh" "$BASS_REPO_DIR/docs/INSTALL.md"; do
    grep -q 'bass-1\.6-x86_64\.iso' "$f" || { echo "no bass-1.6-x86_64.iso in $f" >&2; return 1; }
  done
  grep -qx 'title    Bass 1.6 (try or install)' "$ISO/efiboot/loader/entries/01-bass-live.conf"
  grep -qx 'title    Bass 1.6 (safe graphics)' "$ISO/efiboot/loader/entries/02-bass-live-safe.conf"
  grep -qx '    versionedName:       Bass 1.6' "$CAL/branding/bass/branding.desc"
  grep -qx '    version:             1.6' "$CAL/branding/bass/branding.desc"
  grep -q 'Installing Bass 1.6\.' "$CAL/branding/bass/show.qml"
  grep -q 'Install Bass 1.6 on this PC' "$ISO/airootfs/usr/local/share/applications/bass-install.desktop"
  ! grep -rnE 'bass-1\.5-x86_64|BASS_1_5|Bass 1\.5([^.0-9]|$)' "$ISO" "$BASS_REPO_DIR/build-iso.sh" \
    "$BASS_REPO_DIR/scripts" "$BASS_REPO_DIR/.github" "$BASS_REPO_DIR/tests/iso" || false
}

@test "packages: bass-meta, Bass-built Calamares, archiso hooks, firmware; nothing banned" {
  pk="$(grep -v '^#' "$ISO/packages.x86_64" | sed '/^$/d')"
  ! grep -qx 'cachyos-calamares' <<<"$pk" || false
  for p in bass-meta bass-calamares mkinitcpio-archiso linux-firmware amd-ucode base btrfs-progs \
    networkmanager arch-install-scripts limine-entry-tool cachyos-v3-mirrorlist; do
    grep -qx "$p" <<<"$pk" || { echo "missing $p"; return 1; }
  done
  ! grep -qxE 'sober|overwolf|yabridge|.*nvidia.*dkms.*|linux' <<<"$pk" || false
}

# section order of a pacman.conf, active sections only
sections() { grep -oE '^\[[a-z0-9-]+\]' "$1" | tr -d '[]' | tr '\n' ' '; }

@test "build pacman.conf: CachyOS v3, then local [bass] (build-time, unsigned ok), then Arch" {
  [ "$(sections "$ISO/pacman.conf")" = "options cachyos-v3 cachyos-core-v3 cachyos-extra-v3 cachyos bass core extra multilib " ]
  grep -A2 '^\[bass\]' "$ISO/pacman.conf" | grep -qx 'SigLevel = Optional TrustAll'
  grep -A2 '^\[bass\]' "$ISO/pacman.conf" | grep -qx 'Server = file:///srv/bass-repo'
  grep -qx 'Architecture = x86_64 x86_64_v3' "$ISO/pacman.conf"
}

@test "installed pacman.conf: CachyOS v3 + Arch; [bass] written commented out with a note" {
  f="$ISO/airootfs/etc/pacman.conf"
  [ "$(sections "$f")" = "options cachyos-v3 cachyos-core-v3 cachyos-extra-v3 cachyos core extra multilib " ]
  grep -q 'enable once signed packages are published' "$f"
  grep -qx '#\[bass\]' "$f"
  grep -qx '#SigLevel = Required' "$f"
  grep -qx 'Architecture = x86_64 x86_64_v3' "$f"
  grep -q '^Server = https://' "$ISO/airootfs/etc/pacman.d/mirrorlist"
}

@test "every Calamares YAML file parses" {
  for f in "$CAL/settings.conf" "$CAL"/modules/*.conf "$CAL/branding/bass/branding.desc"; do
    py 'import sys, yaml; yaml.safe_load(open(sys.argv[1]))' "$f" || { echo "bad YAML: $f"; return 1; }
  done
}

@test "settings.conf: every instance has a Bass-named config file; sequence uses only defined instances" {
  run py '
import os, sys, yaml
cal = sys.argv[1]
s = yaml.safe_load(open(os.path.join(cal, "settings.conf")))
inst = {"%s@%s" % (i["module"], i["id"]): i["config"] for i in s["instances"]}
for key, cfg in inst.items():
    assert "bass" in cfg, "config name must not clash with cachyos-calamares files: " + cfg
    assert os.path.isfile(os.path.join(cal, "modules", cfg)), "missing " + cfg
steps = [m for block in s["sequence"] for mods in block.values() for m in mods]
for m in steps:
    if "@" in m:
        assert m in inst, "undefined instance " + m
assert s["branding"] == "bass"
print(" ".join(steps))
' "$CAL"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "sequence order: prepare after unpackfs and before initcpio/users; post after bootloader, before services" {
  run py '
import sys, yaml
s = yaml.safe_load(open(sys.argv[1]))
ex = [m for b in s["sequence"] if "exec" in b for m in b["exec"]]
i = ex.index
assert i("unpackfs@bass") < i("shellprocess@bass-prepare") < i("initcpiocfg") < i("initcpio")
assert i("shellprocess@bass-prepare") < i("removeuser") < i("users@bass")
assert i("bootloader@bass") < i("shellprocess@bass-post") < i("services-systemd@bass") < i("umount")
show = [m for b in s["sequence"] if "show" in b for m in b["show"]]
assert "partition@bass" in show and "users@bass" in show
' "$CAL/settings.conf"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "partition: Btrfs default, erase preselected, encryption checkbox offered, ESP /boot" {
  run py '
import sys, yaml
p = yaml.safe_load(open(sys.argv[1]))
assert p["defaultFileSystemType"] == "btrfs"
assert p["initialPartitioningChoice"] == "erase"
assert p["enableLuksAutomatedPartitioning"] is True
assert p.get("preCheckEncryption", False) is False
assert p["efiSystemPartition"] == "/boot"
assert p["efi"]["mountPoint"] == "/boot"
assert p["efi"]["recommendedSize"] == p["efiSystemPartitionSize"] == "4096MiB"
assert p["efi"]["minimumSize"] == "2048MiB"
assert p["defaultPartitionTableType"] == "gpt"
' "$CAL/modules/partition-bass.conf"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "mount: @ @home @cache @log (CachyOS layout), snapshots nested, not @snapshots" {
  run py '
import sys, yaml
m = yaml.safe_load(open(sys.argv[1]))
sv = {x["subvolume"]: x["mountPoint"] for x in m["btrfsSubvolumes"]}
for name, mp in {"/@": "/", "/@home": "/home", "/@cache": "/var/cache", "/@log": "/var/log"}.items():
    assert sv.get(name) == mp, name
assert "/@snapshots" not in sv and "/.snapshots" not in sv.values()
' "$CAL/modules/mount-bass.conf"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "bootloader Limine; users zsh without autologin; displaymanager sddm" {
  run py '
import sys, yaml, os
d = sys.argv[1]
b = yaml.safe_load(open(os.path.join(d, "bootloader-bass.conf")))
assert b["efiBootLoader"] == "limine" and "efiBootLoaderVar" not in b
assert not any("mitigations" in k for k in b["kernelParams"])
u = yaml.safe_load(open(os.path.join(d, "users-bass.conf")))
assert u["user"]["shell"] == "/usr/bin/zsh" and u["doAutologin"] is False
assert yaml.safe_load(open(os.path.join(d, "displaymanager-bass.conf")))["displaymanagers"] == ["sddm"]
' "$CAL/modules"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "shellprocess configs run the Bass scripts, which exist and are executable" {
  grep -q 'command: "/etc/calamares/bass/bass-prepare"' "$CAL/modules/shellprocess-bass-prepare.conf"
  grep -q 'command: "/etc/calamares/bass/bass-post"' "$CAL/modules/shellprocess-bass-post.conf"
  [ -x "$CAL/bass/bass-prepare" ] && [ -x "$CAL/bass/bass-post" ]
  grep -q '\["/etc/calamares/bass/bass-post"\]="0:0:755"' "$ISO/profiledef.sh"
}

@test "boot entries: linux-cachyos, archiso search uuid, serial console for the boot test" {
  for e in "$ISO"/efiboot/loader/entries/*.conf; do
    grep -q 'vmlinuz-linux-cachyos' "$e"
    grep -q 'initramfs-linux-cachyos.img' "$e"
    grep -q 'archisosearchuuid=%ARCHISO_UUID%' "$e"
    grep -q 'console=ttyS0,115200 console=tty0' "$e"
    ! grep -q 'mitigations=off' "$e" || false
  done
  grep -qx 'default 01-bass-live.conf' "$ISO/efiboot/loader/loader.conf"
  grep -q "^archiso_image=\"/boot/initramfs-linux-cachyos.img\"" "$ISO/airootfs/etc/mkinitcpio.d/linux-cachyos.preset"
}

@test "boot entries: live overlay scales with RAM (a fixed 4G filled up on real hardware)" {
  for e in "$ISO"/efiboot/loader/entries/*.conf; do
    grep -q 'cow_spacesize=75%' "$e"
  done
}

@test "live session: SDDM autologin into Plasma, NetworkManager on, installer icon" {
  grep -qx 'User=liveuser' "$ISO/airootfs/etc/sddm.conf.d/00-bass-live.conf"
  grep -qx 'Session=plasma.desktop' "$ISO/airootfs/etc/sddm.conf.d/00-bass-live.conf"
  [ "$(readlink "$ISO/airootfs/etc/systemd/system/display-manager.service")" = /usr/lib/systemd/system/sddm.service ]
  [ "$(readlink "$ISO/airootfs/etc/systemd/system/multi-user.target.wants/NetworkManager.service")" = /usr/lib/systemd/system/NetworkManager.service ]
  grep -qx 'Exec=/usr/local/bin/bass-install' "$ISO/airootfs/usr/local/share/applications/bass-install.desktop"
  grep -q 'desk=/home/liveuser/Desktop' "$ISO/airootfs/root/customize_airootfs.sh"
  grep -q '"$desk/bass-install.desktop"' "$ISO/airootfs/root/customize_airootfs.sh"
  grep -q 'calamares' "$ISO/airootfs/usr/local/bin/bass-install"
}

@test "every live-only file in the image is removed by bass-prepare" {
  for f in etc/sudoers.d/00-bass-live etc/polkit-1/rules.d/48-bass-live.rules etc/sddm.conf.d/00-bass-live.conf \
    etc/systemd/system/pacman-init.service etc/systemd/system/etc-pacman.d-gnupg.mount \
    etc/systemd/journald.conf.d/zz-bass-live-volatile.conf etc/systemd/logind.conf.d/00-bass-live-nosuspend.conf \
    etc/mkinitcpio.conf.d/archiso.conf usr/local/bin/bass-install usr/local/share/applications/bass-install.desktop \
    usr/local/share/bass-live; do
    [ -e "$ISO/airootfs/$f" ] || { echo "not in image: $f"; return 1; }
    grep -qx "  /$f" "$CAL/bass/bass-prepare" || { echo "not removed: $f"; return 1; }
  done
}

@test "Zen Browser is installed into the image at build time" {
  grep -q 'flatpak install -y --noninteractive --system flathub app.zen_browser.zen' "$ISO/airootfs/root/customize_airootfs.sh"
  # the image must never ship a pacman master key
  grep -q 'rm -rf /etc/pacman.d/gnupg' "$ISO/airootfs/root/customize_airootfs.sh"
}

@test "Calamares branding exists and names Bass" {
  grep -q 'productName:         Bass' "$CAL/branding/bass/branding.desc"
  grep -q 'bootloaderEntryName: Bass' "$CAL/branding/bass/branding.desc"
  [ -f "$CAL/branding/bass/show.qml" ]
  [ "$(readlink "$CAL/branding/bass/logo.png")" = /usr/share/plymouth/themes/bass/logo.png ]
  grep -qx 'plymouth/bass/logo.png /usr/share/plymouth/themes/bass/logo.png 644' "$BASS_REPO_DIR/packages/bass-branding/files.manifest"
  grep -q 'contents/screenshot.png 644' "$BASS_REPO_DIR/packages/bass-branding/files.manifest"
}

@test "live volatile journal drop-in sorts after bass-settings' persistent one" {
  live="$(ls "$ISO/airootfs/etc/systemd/journald.conf.d/")"
  [ "$live" = zz-bass-live-volatile.conf ]
  per="$(awk '$2 ~ /journald.conf.d/ { n=split($2, a, "/"); print a[n] }' "$BASS_REPO_DIR/packages/bass-settings/files.manifest")"
  [ -n "$per" ]
  [ "$(printf '%s\n%s\n' "$per" "$live" | LC_ALL=C sort | tail -1)" = "$live" ]
}

@test "Limine splash image is a file bass-branding installs" {
  img="$(sed -n 's/^limineSplashLogo: *"\(.*\)"$/\1/p' "$CAL/modules/bootloader-bass.conf")"
  [ -n "$img" ]
  grep -q " $img 644$" "$BASS_REPO_DIR/packages/bass-branding/files.manifest"
}

@test "install replay checks the initramfs was rebuilt after the overlay drop-in" {
  grep -q -- '-newer "$dropin"' "$BASS_REPO_DIR/tests/iso/install-replay.sh"
}

@test "kernel cmdline gets splash: plymouth is a bass-branding dependency" {
  grep -qE "^depends=\(.*'plymouth'" "$BASS_REPO_DIR/packages/bass-branding/PKGBUILD"
}

@test "workflow: iso job needs build, uses the bass-packages artifact, boots, uploads bass-iso for 14 days" {
  run py '
import sys, yaml
w = yaml.safe_load(open(sys.argv[1]))
j = w["jobs"]["iso"]
assert "workflow_dispatch" in j["if"] and "[iso]" in j["if"] and "pull_request" not in j["if"]
assert j["needs"] == "build" or j["needs"] == ["build"]
steps = j["steps"]
uses = [s.get("uses", "") for s in steps]
dl = [s for s in steps if s.get("uses", "").startswith("actions/download-artifact")]
assert dl and dl[0]["with"]["name"] == "bass-packages"
runs = "\n".join(s.get("run", "") for s in steps)
assert "scripts/ci-iso-job.sh" in runs and "--privileged" in runs
assert "kvm" in runs
live = [s for s in steps if "tests/iso/smoke.sh" in s.get("run", "") and "--install" not in s.get("run", "")]
assert live and not live[0].get("continue-on-error", False)
inst = [s for s in steps if "smoke.sh --install" in s.get("run", "")]
assert inst and inst[0].get("continue-on-error") is True
up = [s for s in steps if s.get("uses", "").startswith("actions/upload-artifact") and s["with"]["name"] == "bass-iso"]
assert up and up[0]["with"]["retention-days"] == 14
for n, d in (("bass-packages", 14), ("bass-iso-logs", 7)):
    u = [x for j2 in w["jobs"].values() for x in j2["steps"] if x.get("uses", "").startswith("actions/upload-artifact") and x["with"]["name"] == n]
    assert u and all(x["with"]["retention-days"] == d for x in u), n
assert ".sha256" in up[0]["with"]["path"] and ".iso" in up[0]["with"]["path"]
assert steps.index(up[0]) < steps.index(live[0])  # ISO is downloadable even if the boot test fails
assert "release" not in runs
' "$WF"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "smoke.sh fails without an ISO and with bad usage" {
  run "$BASS_REPO_DIR/tests/iso/smoke.sh" "$BASS_ROOT/none.iso"
  [ "$status" -eq 1 ]
  [[ "$output" == *"ISO not found"* ]]
  run "$BASS_REPO_DIR/tests/iso/smoke.sh"
  [ "$status" -eq 2 ]
}

fake_vm() {
  export PATH="$BASS_REPO_DIR/tests/iso/fake:$PATH"
  touch "$BASS_ROOT/code.fd" "$BASS_ROOT/vars.fd" "$BASS_ROOT/bass.iso"
  run timeout 60 python3 -I "$BASS_REPO_DIR/tests/iso/qemu_serial.py" live --iso "$BASS_ROOT/bass.iso" \
    --code "$BASS_ROOT/code.fd" --vars "$BASS_ROOT/vars.fd" --logdir "$BASS_ROOT/logs" --boot-timeout 20
}

@test "boot driver passes on a VM that is Bass (fake QEMU)" {
  printf 'NAME="Bass"\nID=bass\nPRETTY_NAME="Bass 1.6"\n' >"$BASS_ROOT/osrel"
  export FAKE_OSREL="$BASS_ROOT/osrel"
  fake_vm
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [[ "$output" == *'PASS os-release has NAME="Bass"'* ]]
  [[ "$output" == *'PASS bass version prints "Bass 1.6"'* ]]
  [[ "$output" == *'PASS installer (Calamares) finds all its libraries'* ]]
  grep -q 'accel=kvm' "$BASS_TEST_LOG"
  grep -q 'if=pflash,format=raw,readonly=on' "$BASS_TEST_LOG"
  grep -q -- '-serial stdio' "$BASS_TEST_LOG"
  [ -s "$BASS_ROOT/logs/live-serial.log" ]
}

@test "boot driver fails when the VM is not Bass (fake QEMU)" {
  printf 'NAME="Arch Linux"\nID=arch\n' >"$BASS_ROOT/osrel"
  export FAKE_OSREL="$BASS_ROOT/osrel" FAKE_BASS_VERSION="Bass 0.9"
  fake_vm
  [ "$status" -eq 1 ]
  [[ "$output" == *'FAIL os-release has NAME="Bass"'* ]]
  [[ "$output" == *'FAIL bass version'* ]]
}

@test "build-iso.sh mirrors CI in a privileged podman archlinux container" {
  b="$BASS_REPO_DIR/build-iso.sh"
  [ -x "$b" ]
  grep -q 'podman run' "$b"
  grep -q -- '--privileged' "$b"
  grep -q 'archlinux' "$b"
  grep -q 'scripts/ci-build-job.sh' "$b"
  grep -q 'scripts/ci-iso-job.sh' "$b"
}

@test "ISO scripts pass shellcheck" {
  shellcheck -x "$BASS_REPO_DIR/build-iso.sh" "$BASS_REPO_DIR/scripts/ci-iso-job.sh" \
    "$BASS_REPO_DIR"/tests/iso/*.sh "$ISO/profiledef.sh" "$ISO/airootfs/root/customize_airootfs.sh" \
    "$ISO/airootfs/usr/local/bin/bass-install"
}

@test "installer branding carries the same version as os-release" {
  local v d="$BASS_REPO_DIR/iso/airootfs/etc/calamares/branding/bass/branding.desc"
  v="$(sed -n 's/^VERSION_ID=//p' "$BASS_REPO_DIR/packages/bass-branding/os-release")"
  grep -qE "^    version: +$v$" "$d"
  grep -qE "^    shortVersion: +$v$" "$d"
  grep -qE "^    versionedName: +Bass $v$" "$d"
  grep -q "iso_version=\"$v\"" "$BASS_REPO_DIR/iso/profiledef.sh"
  grep -q "BASS_VERSION=\"$v\"" "$BASS_REPO_DIR/packages/bass-cli/lib/common.sh"
}

@test "workflow: packages travel as one tar (epoch ':' in file names breaks upload-artifact)" {
  run py '
import sys, yaml
w = yaml.safe_load(open(sys.argv[1]))
b = w["jobs"]["build"]["steps"]
up = [s for s in b if s.get("uses", "").startswith("actions/upload-artifact")][0]
assert up["with"]["path"] == "bass-packages.tar", up
pack = [s for s in b if "tar -cf ../bass-packages.tar" in s.get("run", "")]
assert pack and b.index(pack[0]) < b.index(up)
sp = w["jobs"]["sign-publish"]["steps"]
assert any("tar -C out -xf out/bass-packages.tar" in s.get("run", "") for s in sp)
' "$WF"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  grep -q 'tar -C "$pkgs" -xf "$pkgs/bass-packages.tar"' "$BASS_REPO_DIR/scripts/ci-iso-job.sh"
}

@test "ISO job installs what ci-cachyos-repos.sh needs before running it (python)" {
  local j="$BASS_REPO_DIR/scripts/ci-iso-job.sh" inst call
  grep -q '^python - <<' "$BASS_REPO_DIR/scripts/ci-cachyos-repos.sh"
  inst="$(grep -n '^pacman -Syu .*--needed .*\bpython\b' "$j" | head -1 | cut -d: -f1)"
  call="$(grep -n '^scripts/ci-cachyos-repos.sh' "$j" | head -1 | cut -d: -f1)"
  [ -n "$inst" ] && [ -n "$call" ] && [ "$inst" -lt "$call" ]
  # the build job installs python too (its package list continues on the next line)
  grep -A1 'pacman -Syu --noconfirm --needed base-devel' "$BASS_REPO_DIR/scripts/ci-build-job.sh" | grep -qw python
}

@test "live initramfs hooks only use binaries the image has (no memdisk without syslinux)" {
  local h="$BASS_REPO_DIR/iso/airootfs/etc/mkinitcpio.conf.d/archiso.conf"
  grep -q '^HOOKS=(.*\barchiso\b.*)' "$h"
  if grep -q '^HOOKS=(.*\bmemdisk\b' "$h"; then
    grep -qx syslinux "$BASS_REPO_DIR/iso/packages.x86_64"
  fi
}

@test "offline package download in the image build skips pacman's free-space check" {
  local c="$BASS_REPO_DIR/iso/airootfs/root/customize_airootfs.sh"
  grep -q "sed -e '/^\\\\\[options\\\\\]/a DisableSandbox' -e '/^CheckSpace/d' /etc/pacman.conf" "$c"
  grep -A1 'CheckSpace/d' "$c" | grep -q -- '--cachedir /opt/bass-offline'
}

@test "ISO job retries mkarchiso from a clean work dir (CachyOS mirror sync 404s)" {
  local j="$BASS_REPO_DIR/scripts/ci-iso-job.sh"
  grep -q 'for try in 1 2 3; do' "$j"
  grep -A2 'for try in 1 2 3; do' "$j" | grep -q 'rm -rf "$work"'
  grep -q 'mkarchiso failed 3 times' "$j"
}

@test "live image is marked up to date at build time and the boot test allows 15 min" {
  local c="$BASS_REPO_DIR/iso/airootfs/root/customize_airootfs.sh"
  grep -qx 'ldconfig' "$c"
  grep -qx 'touch /etc/.updated /var/.updated' "$c"
  [ "$(tail -n 1 "$c")" = 'touch /etc/.updated /var/.updated' ]
  grep -q 'default=900' "$BASS_REPO_DIR/tests/iso/qemu_serial.py"
}

@test "systemd-firstboot is masked: its console prompt would stop the boot (live and installed)" {
  local m="$BASS_REPO_DIR/iso/airootfs/etc/systemd/system/systemd-firstboot.service"
  [ -L "$m" ]
  [ "$(readlink "$m")" = /dev/null ]
  # bass-prepare/bass-post must not unmask it on the installed system
  ! grep -q 'systemd-firstboot' "$BASS_REPO_DIR/iso/airootfs/etc/calamares/bass/bass-prepare" "$BASS_REPO_DIR/iso/airootfs/etc/calamares/bass/bass-post"
}

@test "boot driver fails when the installer is missing a library (fake QEMU)" {
  printf 'NAME="Bass"\nID=bass\n' >"$BASS_ROOT/osrel"
  export FAKE_OSREL="$BASS_ROOT/osrel" FAKE_LDD_MISSING=libkpmcore.so.13
  fake_vm
  [ "$status" -eq 1 ]
  [[ "$output" == *'FAIL installer (Calamares) finds all its libraries'* ]]
  [[ "$output" == *'libkpmcore.so.13 => not found'* ]]
}

@test "Calamares is built by Bass from CachyOS's fork, pinned, replacing cachyos-calamares" {
  P="$BASS_REPO_DIR/packages/aur/bass-calamares/PKGBUILD"
  grep -qx 'pkgname=bass-calamares' "$P"
  grep -q "provides=('calamares' 'cachyos-calamares')" "$P"
  grep -q "conflicts=('calamares' 'cachyos-calamares')" "$P"
  grep -qE '^source=\(calamares::"git\+https://github.com/CachyOS/cachyos-calamares.git#commit=[0-9a-f]{40}"$' "$P"
  grep -q "'kpmcore'" "$P"
  # erase page defaults to btrfs even where kpmcore does not resolve the name
  grep -q 'bass-default-btrfs.patch' "$P"
  grep -q 'patch -Np1 -i "${srcdir}/bass-default-btrfs.patch"' "$P"
  grep -q 'fsType = FileSystem::Btrfs;' "$BASS_REPO_DIR/packages/aur/bass-calamares/bass-default-btrfs.patch"
  sum="$(sha256sum "$BASS_REPO_DIR/packages/aur/bass-calamares/bass-default-btrfs.patch" | cut -d' ' -f1)"
  grep -q "$sum" "$P"
  grep -q 'bass-calamares' "$ISO/airootfs/etc/calamares/bass/bass-post"
}
