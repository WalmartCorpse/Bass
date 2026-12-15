load helpers
bats_require_minimum_version 1.5.0

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export BASS_CMD="$BASS"
  CLI="$BASS_REPO_DIR/packages/bass-cli"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  FX="$BASS_ROOT/fx"
  mkdir -p "$FX" "$BASS_ROOT/etc" "$BASS_ROOT/var/log" "$BASS_ROOT/var/lib/bass"
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/snapper" "$FX/snapper"
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/journalctl-boot" "$FX/journalctl"
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/findmnt-report" "$FX/findmnt"
  echo "595.45.04" >"$FX/nvidia-smi"
  echo "QR-IMAGE" >"$FX/qrencode"
  export BASS_STUB_FIXTURES="$FX"
  printf 'NAME="Bass"\nVERSION_ID=1.0\nBUILD_ID=2026.12.12\n' >"$BASS_ROOT/etc/os-release"
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/pacman.log-report" "$BASS_ROOT/var/log/pacman.log"
  OUT="$BASS_ROOT/report.txt"
}
teardown() { teardown_bass_env; }

collect() { "$BASS" report collect --boot "${1:-0}" --out "$OUT"; }

@test "report has sections in order" {
  run collect
  [ "$status" -eq 0 ]
  n=0
  for pat in '^BASS BOOT REPORT  code [0-9A-F]\{8\}$' '^Bass 1.0 build 2026.12.12$' '^Kernel .*  NVIDIA 595.45.04$' \
    '^Last update 2026-12-12: 3 packages (linux-cachyos, nvidia-utils, mesa)$' '^Failed: ' '^Errors:$' '^Disks: ' '^\[1\] Roll back to last working snapshot  \[2\] Retry  \[3\] Terminal  \[4\] More log$'; do
    l="$(grep -n -- "$pat" "$OUT" | head -1 | cut -d: -f1)"
    [ -n "$l" ] || { echo "missing: $pat"; cat "$OUT"; return 1; }
    [ "$l" -gt "$n" ] || { echo "out of order: $pat"; return 1; }
    n="$l"
  done
}

@test "failed units come from the journal, comma separated" {
  collect
  grep -qx 'Failed: sddm.service, home.mount' "$OUT"
}

@test "at most 15 error lines, newest kept, long lines cut" {
  collect
  c="$(awk '/^Errors:$/{f=1;next} /^Disks:/{f=0} f' "$OUT" | wc -l)"
  [ "$c" -eq 15 ]
  grep -q 'final-error-line' "$OUT"
  ! grep -q 'first-noise-line-0001' "$OUT" || false
  ! awk 'length($0) > 100' "$OUT" | grep -q . || false
}

@test "duplicates and known-noisy sources are dropped" {
  collect
  [ "$(grep -c 'duplicate-me' "$OUT")" -eq 1 ]
  ! grep -q 'ACPI BIOS Error' "$OUT" || false
}

@test "secret lines are never included in the report, the full log or the QR payload" {
  collect
  "$BASS" report payload --file "$OUT" >"$BASS_ROOT/payload"
  base64 -d "$BASS_ROOT/payload" | gunzip >"$BASS_ROOT/decoded"
  [ -s "$BASS_ROOT/decoded" ]
  grep -q 'final-error-line' "$BASS_ROOT/decoded"
  for f in "$OUT" "$OUT.full" "$BASS_ROOT/decoded" "$BASS_ROOT/payload"; do
    for s in hunter2 'password=x' 'token=abc' 'wpa key' 'psk=' 'passwd' 'secret' 'Authorization' 'Cookie' 'SuperSecretKey' 'LEAKME'; do
      if grep -qiF -- "$s" "$f"; then echo "leak of '$s' in $f"; return 1; fi
    done
  done
}

@test "code is first 8 hex of sha256 of the report body, uppercase" {
  collect
  want="$(tail -n +2 "$OUT" | sha256sum | cut -c1-8 | tr a-f A-F)"
  [ "$(head -1 "$OUT")" = "BASS BOOT REPORT  code $want" ]
}

@test "QR payload fits in 2900 bytes and drops oldest lines first" {
  collect
  # make the full log huge
  for i in $(seq 1 3000); do echo "[ $i.000000] host kernel: filler error number $i $RANDOM$RANDOM$RANDOM"; done >>"$OUT.full"
  echo "[ 9999.000000] host kernel: the-very-last-line" >>"$OUT.full"
  run "$BASS" report payload --file "$OUT"
  [ "$status" -eq 0 ]
  [ "${#output}" -le 2900 ]
  decoded="$(printf '%s' "$output" | base64 -d | gunzip)"
  [[ "$decoded" == *the-very-last-line* ]]
  [[ "$decoded" != *"first-noise-line-0001"* ]]
  [[ "$decoded" == "BASS BOOT REPORT"* ]]
}

@test "payload honours a smaller byte budget" {
  collect
  for i in $(seq 1 500); do echo "[ $i.0] host kernel: filler $RANDOM$RANDOM"; done >>"$OUT.full"
  run "$BASS" report payload --file "$OUT" --max 1200
  [ "${#output}" -le 1200 ]
}

@test "previous boot failed detected from marker" {
  echo "00000000-old-boot-id" >"$BASS_ROOT/var/lib/bass/boot-in-progress"
  run "$BASS" report status --json
  [ "$status" -eq 0 ]
  [ "$(jq -r .previous_boot_failed <<<"$output")" = "true" ]
}

@test "status says false without a marker, and false for the current boot's own marker" {
  run "$BASS" report status --json
  [ "$(jq -r .previous_boot_failed <<<"$output")" = "false" ]
  [ "$(jq -r .report <<<"$output")" = "null" ]
  cat /proc/sys/kernel/random/boot_id >"$BASS_ROOT/var/lib/bass/boot-in-progress"
  run "$BASS" report status --json
  [ "$(jq -r .previous_boot_failed <<<"$output")" = "false" ]
}

@test "boot-begin with a stale marker collects boot -1 and writes a fresh marker" {
  echo "00000000-old-boot-id" >"$BASS_ROOT/var/lib/bass/boot-in-progress"
  run "$BASS" report boot-begin
  [ "$status" -eq 0 ]
  assert_called "journalctl -b -1 -p err --no-pager -o short-monotonic"
  [ "$(cat "$BASS_ROOT/var/lib/bass/boot-in-progress")" = "$(cat /proc/sys/kernel/random/boot_id)" ]
  run "$BASS" report status --json
  [ "$(jq -r .previous_boot_failed <<<"$output")" = "true" ]
  rep="$(jq -r .report <<<"$output")"
  [[ "$rep" == "$BASS_ROOT"/var/lib/bass/reports/*.txt ]]
  [ -s "$rep" ]
  [[ "$(jq -r .code <<<"$output")" =~ ^[0-9A-F]{8}$ ]]
}

@test "boot-begin without a marker only writes the marker and clears the failure flag" {
  mkdir -p "$BASS_ROOT/var/lib/bass/reports"
  echo x >"$BASS_ROOT/var/lib/bass/previous-boot-failed"
  run "$BASS" report boot-begin
  [ "$status" -eq 0 ]
  [ -s "$BASS_ROOT/var/lib/bass/boot-in-progress" ]
  [ ! -e "$BASS_ROOT/var/lib/bass/previous-boot-failed" ]
  ! grep -q '^journalctl' "$BASS_TEST_LOG" || false
}

@test "boot-ok removes the marker only when an active graphical user session exists" {
  echo id >"$BASS_ROOT/var/lib/bass/boot-in-progress"
  run "$BASS" report boot-ok
  [ "$status" -eq 0 ]
  [ -e "$BASS_ROOT/var/lib/bass/boot-in-progress" ]
  mkdir -p "$BASS_ROOT/run/systemd/sessions"
  printf 'STATE=active\nCLASS=greeter\nTYPE=wayland\n' >"$BASS_ROOT/run/systemd/sessions/c1"
  run "$BASS" report boot-ok
  [ -e "$BASS_ROOT/var/lib/bass/boot-in-progress" ]
  printf 'STATE=active\nCLASS=user\nTYPE=wayland\n' >"$BASS_ROOT/run/systemd/sessions/2"
  run "$BASS" report boot-ok
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/var/lib/bass/boot-in-progress" ]
  assert_called "systemctl stop --no-block bass-boot-ok.timer"
}

@test "boot-ok is a no-op success when there is no marker" {
  run "$BASS" report boot-ok
  [ "$status" -eq 0 ]
}

@test "show --last prints the newest saved report; fails with 3 when none" {
  run "$BASS" report show --last
  [ "$status" -eq 3 ]
  mkdir -p "$BASS_ROOT/var/lib/bass/reports"
  collect
  cp "$OUT" "$BASS_ROOT/var/lib/bass/reports/2026-12-12T18-40-00.txt"
  run "$BASS" report show --last
  [ "$status" -eq 0 ]
  [[ "$output" == "BASS BOOT REPORT"* ]]
}

@test "show can put the QR between Disks and the options" {
  collect
  run "$BASS" report show --file "$OUT" --qr-rows 200
  [ "$status" -eq 0 ]
  d="$(grep -n '^Disks:' <<<"$output" | cut -d: -f1)"
  q="$(grep -n 'QR-IMAGE' <<<"$output" | cut -d: -f1)"
  o="$(grep -n '^\[1\]' <<<"$output" | cut -d: -f1)"
  [ "$d" -lt "$q" ] && [ "$q" -lt "$o" ]
}

@test "rollback target is the newest snapshot older than the last update" {
  export BASS_CMD="$BASS_REPO_DIR/tests/stubs/bass"
  run "$BASS" report rollback
  [ "$status" -eq 0 ]
  # pacman.log update started 2026-12-12T18:02:00; snapshots: 1 (12-10), 11 (18:00:00), 12 (18:03:41)
  assert_called "bass snapshot restore 11"
}

@test "rollback exits 3 when no snapshot predates the update" {
  export BASS_CMD="$BASS_REPO_DIR/tests/stubs/bass"
  sed -i 's/2026-12-12T18:02:00/2026-12-09T08:00:00/' "$BASS_ROOT/var/log/pacman.log"
  run "$BASS" report rollback
  [ "$status" -eq 3 ]
  ! grep -q 'snapshot restore' "$BASS_TEST_LOG" || false
}

@test "bootreport UI: key 3 in emergency mode returns to the shell, report shown, never blocks" {
  export BASS_LIB
  run bash -c "printf 3 | '$CLI/libexec/bass-bootreport' --mode emergency"
  [ "$status" -eq 0 ]
  [[ "$output" == *"BASS BOOT REPORT"* ]]
  [[ "$output" == *"[3] Terminal"* ]]
}

@test "bootreport UI: key 2 in emergency mode asks systemd to continue boot" {
  export BASS_LIB
  run bash -c "printf 2 | '$CLI/libexec/bass-bootreport' --mode emergency"
  [ "$status" -eq 0 ]
  assert_called "systemctl --no-block default"
}

@test "bootreport UI: emergency mode times out into the shell when idle" {
  export BASS_LIB
  run bash -c "'$CLI/libexec/bass-bootreport' --mode emergency --timeout 1 </dev/null"
  [ "$status" -eq 0 ]
}

@test "bootreport UI refuses tty1" {
  export BASS_LIB
  run "$CLI/libexec/bass-bootreport" --mode dm --tty tty1
  [ "$status" -eq 2 ]
}

@test "bootreport UI uses the big terminus font only when installed" {
  export BASS_LIB
  mkdir -p "$BASS_ROOT/usr/share/kbd/consolefonts"
  run bash -c "printf 3 | '$CLI/libexec/bass-bootreport' --mode emergency"
  ! grep -q '^setfont' "$BASS_TEST_LOG" || false
  : >"$BASS_ROOT/usr/share/kbd/consolefonts/ter-v32b.psf.gz"
  run bash -c "printf 3 | '$CLI/libexec/bass-bootreport' --mode emergency"
  assert_called "setfont ter-v32b"
}

@test "systemd units: begin ordered after /var and early, ok needs a graphical target" {
  b="$SETTINGS/systemd/bass-boot-begin.service"
  grep -qx 'DefaultDependencies=no' "$b"
  grep -q '^RequiresMountsFor=.*/var/lib/bass' "$b"
  grep -q '^After=.*local-fs.target' "$b"
  grep -q '^Before=.*sysinit.target' "$b"
  grep -q 'ExecStart=.*bass report boot-begin' "$b"
  grep -qx 'WantedBy=sysinit.target' "$b"
  o="$SETTINGS/systemd/bass-boot-ok.service"
  grep -qx 'Requisite=graphical.target' "$o"
  grep -qx 'After=graphical.target' "$o"
  ! grep -q '^\[Install\]' "$o" || false
  grep -q 'ExecStart=.*bass report boot-ok' "$o"
  grep -q '^OnUnitInactiveSec=' "$SETTINGS/systemd/bass-boot-ok.timer"
  grep -qx 'WantedBy=timers.target' "$SETTINGS/systemd/bass-boot-ok.timer"
}

@test "emergency and rescue drop-ins run the report then keep the normal shell" {
  for u in emergency rescue; do
    f="$SETTINGS/systemd/$u.service.d/bass.conf"
    grep -qx '\[Service\]' "$f"
    grep -qx 'ExecStartPre=-/usr/lib/bass/bass-bootreport --mode emergency' "$f"
    ! grep -q '^ExecStart=' "$f" || false
    grep -qx 'TimeoutStartSec=infinity' "$f"
  done
}

@test "display-manager failure shows the report on tty2 via a template unit, never tty1" {
  f="$SETTINGS/systemd/display-manager.service.d/bass-onfailure.conf"
  grep -qx 'OnFailure=bass-bootreport@tty2.service' "$f"
  t="$CLI/systemd/bass-bootreport@.service"
  grep -q 'ExecStart=/usr/lib/bass/bass-bootreport --mode dm --tty %I' "$t"
  grep -q 'Conflicts=.*getty@%i.service' "$t"
  grep -q 'TTYPath=/dev/%I' "$t"
  ! grep -q 'tty1' "$t" "$f" || false
}

@test "presets enable the boot markers; packaging installs everything" {
  grep -qx 'enable bass-boot-begin.service' "$SETTINGS/systemd/81-bass-settings.preset"
  grep -qx 'enable bass-boot-ok.timer' "$SETTINGS/systemd/81-bass-settings.preset"
  grep -q 'systemctl preset .*bass-boot-begin.service' "$SETTINGS/bass-settings.install"
  grep -q 'bass-bootreport@.service' "$CLI/PKGBUILD"
  grep -q 'libexec/bass-bootreport' "$CLI/PKGBUILD"
  grep -q "'terminus-font'" "$CLI/PKGBUILD"
  grep -q "'libqrencode'\|'qrencode'" "$CLI/PKGBUILD"
  grep -qx 'd /var/lib/bass/reports 0750 root wheel -' "$CLI/tmpfiles/bass.conf"
  [ -x "$CLI/libexec/bass-bootreport" ]
  grep -qx 'enable bass-boot-reached.service' "$SETTINGS/systemd/81-bass-settings.preset"
  grep -qx 'enable bass-boot-session-ok.service' "$CLI/systemd/80-bass-user.preset"
  grep -q 'user/bass-boot-session-ok.service' "$CLI/PKGBUILD"
  for p in systemd/bass-boot-reached.service systemd/bass-boot-begin.service systemd/bass-boot-ok.service systemd/bass-boot-ok.timer \
    systemd/emergency.service.d/bass.conf systemd/rescue.service.d/bass.conf \
    systemd/display-manager.service.d/bass-onfailure.conf; do
    grep -q "^$p " "$SETTINGS/files.manifest"
  done
}

@test "journald keeps the journal on disk so boot -1 can be read" {
  grep -qx 'Storage=persistent' "$SETTINGS/journald/bass-persistent.conf"
  grep -q '^journald/bass-persistent.conf /usr/lib/systemd/journald.conf.d/' "$SETTINGS/files.manifest"
}

@test "boot -1 report reads NVIDIA from that boot's journal; boot-begin never calls nvidia-smi" {
  echo "00000000-old-boot-id" >"$BASS_ROOT/var/lib/bass/boot-in-progress"
  run "$BASS" report boot-begin
  [ "$status" -eq 0 ]
  ! grep -q '^nvidia-smi' "$BASS_TEST_LOG" || false
  grep -q 'NVIDIA 595.44.00$' "$(jq -r .report <<<"$("$BASS" report status)")"
  grep -q '^timeout\|journalctl' "$BASS_TEST_LOG"
}

@test "report files are 0640, marker and failure flag stay 0644 (user must read them)" {
  echo "old" >"$BASS_ROOT/var/lib/bass/boot-in-progress"
  chmod 600 "$BASS_ROOT/var/lib/bass/boot-in-progress"
  "$BASS" report boot-begin
  rep="$(jq -r .report <<<"$("$BASS" report status)")"
  [ "$(stat -c %a "$rep")" = 640 ]
  [ "$(stat -c %a "$rep.full")" = 640 ]
  [ "$(stat -c %a "$BASS_ROOT/var/lib/bass/boot-in-progress")" = 644 ]
  [ "$(stat -c %a "$BASS_ROOT/var/lib/bass/previous-boot-failed")" = 644 ]
}

@test "status survives an unreadable or vanished report file without stderr noise" {
  mkdir -p "$BASS_ROOT/var/lib/bass/reports"
  ln -s /nonexistent "$BASS_ROOT/var/lib/bass/reports/2026-01-01T00-00-00.txt"
  run --separate-stderr "$BASS" report status
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .code <<<"$output")" = "null" ]
}

@test "boot-ok-session does nothing for users outside wheel" {
  mkdir -p "$BASS_ROOT/pbin"
  printf '#!/bin/sh\necho users video\n' >"$BASS_ROOT/pbin/id"
  chmod +x "$BASS_ROOT/pbin/id"
  PATH="$BASS_ROOT/pbin:$PATH" run "$BASS" report boot-ok-session
  [ "$status" -eq 0 ]
  ! grep -q 'bass-root boot-ok' "$BASS_TEST_LOG" || false
}

@test "snapper list is bounded by a timeout and boot-reached waits for /var" {
  grep -q 'timeout 30 snapper' "$CLI/lib/snapshot.sh"
  grep -qx 'RequiresMountsFor=/var/lib/bass' "$SETTINGS/systemd/bass-boot-reached.service"
}

@test "indented continuation lines are dropped" {
  collect
  ! grep -q 'api_value' "$OUT" "$OUT.full" || false
}

@test "failed unit names are not secret-filtered" {
  printf '[ 1.0] host systemd[1]: wpa_supplicant.service: Failed with result '"'"'exit-code'"'"'.\n' >>"$FX/journalctl"
  collect
  grep -q '^Failed: .*wpa_supplicant.service' "$OUT"
}

@test "snapshot listing uses snapper --no-dbus when BASS_SNAPPER_NODBUS is set" {
  export BASS_CMD="$BASS_REPO_DIR/tests/stubs/bass"
  BASS_SNAPPER_NODBUS=1 run "$BASS" report rollback
  [ "$status" -eq 0 ]
  assert_called "snapper --no-dbus --jsonout -c root list"
}

@test "rollback explains itself when /var/log/pacman.log is missing" {
  rm "$BASS_ROOT/var/log/pacman.log"
  run "$BASS" report rollback
  [ "$status" -eq 3 ]
  [[ "$output" == *"pacman.log"* ]]
}

@test "boot-shutdown clears the marker only while the system is stopping" {
  echo id >"$BASS_ROOT/var/lib/bass/boot-in-progress"
  run "$BASS" report boot-shutdown
  [ -e "$BASS_ROOT/var/lib/bass/boot-in-progress" ]
  mkdir -p "$BASS_ROOT/fx2"
  echo stopping >"$BASS_ROOT/fx2/systemctl"
  BASS_STUB_FIXTURES="$BASS_ROOT/fx2" run "$BASS" report boot-shutdown
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/var/lib/bass/boot-in-progress" ]
  grep -q 'ExecStop=.*bass report boot-shutdown' "$SETTINGS/systemd/bass-boot-reached.service"
  grep -qx 'WantedBy=graphical.target' "$SETTINGS/systemd/bass-boot-reached.service"
}

@test "boot-ok-session asks bass-root, which clears the marker for a graphical session" {
  echo id >"$BASS_ROOT/var/lib/bass/boot-in-progress"
  mkdir -p "$BASS_ROOT/run/systemd/sessions" "$BASS_ROOT/pbin"
  printf 'STATE=active\nCLASS=user\nTYPE=x11\n' >"$BASS_ROOT/run/systemd/sessions/3"
  printf '#!/bin/sh\n[ "$1" = -nG ] && echo users wheel || exec /usr/bin/id "$@"\n' >"$BASS_ROOT/pbin/id"
  chmod +x "$BASS_ROOT/pbin/id"
  PATH="$BASS_ROOT/pbin:$PATH" run "$BASS" report boot-ok-session
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boot-ok"
  [ ! -e "$BASS_ROOT/var/lib/bass/boot-in-progress" ]
  grep -q 'ExecStart=.*bass report boot-ok-session' "$CLI/systemd/bass-boot-session-ok.service"
  grep -qx 'WantedBy=graphical-session.target' "$CLI/systemd/bass-boot-session-ok.service"
}

@test "bootreport emergency: every read times out into the shell (more-log page, rollback prompt)" {
  export BASS_LIB
  run bash -c "(printf 4; sleep 5) | '$CLI/libexec/bass-bootreport' --mode emergency --timeout 1"
  [ "$status" -eq 0 ]
  run bash -c "(printf 1; sleep 5) | '$CLI/libexec/bass-bootreport' --mode emergency --timeout 1"
  [ "$status" -eq 0 ]
}

@test "bootreport dm: retry resets failed state, restarts, and exits when the login screen is active" {
  export BASS_LIB BASS_BOOTREPORT_WAIT=0
  run bash -c "printf 2 | '$CLI/libexec/bass-bootreport' --mode dm"
  [ "$status" -eq 0 ]
  assert_called "systemctl reset-failed display-manager.service"
  assert_called "systemctl restart display-manager.service"
  assert_called "systemctl is-active --quiet display-manager.service"
  assert_called "chvt 1"
}

@test "bootreport dm: retry that fails switches back to the report VT" {
  export BASS_LIB BASS_BOOTREPORT_WAIT=0
  mkdir -p "$BASS_ROOT/fx3"
  echo "3 is-active*" >"$BASS_ROOT/fx3/systemctl.rc"
  BASS_STUB_FIXTURES="$BASS_ROOT/fx3" run bash -c "printf 2 | '$CLI/libexec/bass-bootreport' --mode dm"
  [ "$status" -eq 0 ]
  assert_called "chvt 2"
  ! grep -qx 'chvt 1' "$BASS_TEST_LOG" || false
}

@test "bootreport option 1 reboot falls back to a plain reboot when the loader menu flag is unsupported (Limine)" {
  export BASS_LIB
  mkdir -p "$BASS_ROOT/fx4"
  echo "1 reboot --boot-loader-menu*" >"$BASS_ROOT/fx4/systemctl.rc"
  BASS_STUB_FIXTURES="$BASS_ROOT/fx4" run bash -c "(printf 1; sleep 1; printf y; sleep 1; printf x) | '$CLI/libexec/bass-bootreport' --mode emergency --timeout 3"
  assert_called "systemctl reboot --boot-loader-menu=60"
  assert_called "systemctl reboot"
}

# --- 1.2.1: boot failures inside the initramfs (systemd hook) ---

HOOK_REL=initcpio/install/bass-report

# initrd_env [found]: the initramfs as it looks after a failed switch-root.
initrd_env() {
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/journalctl-initrd" "$FX/journalctl"
  echo "initrd-switch-root.service loaded failed failed Switch Root" >"$FX/systemctl"
  printf 'nvme0n1 931.5G \nnvme0n1p1 4G vfat\nnvme0n1p2 927.5G btrfs\n' >"$FX/lsblk"
  mkdir -p "$BASS_ROOT/proc" "$BASS_ROOT/dev/disk/by-uuid" "$BASS_ROOT/sysroot"
  echo 'BOOT_IMAGE=/vmlinuz-linux-cachyos quiet nowatchdog splash rw rootflags=subvol=/@ root=UUID=0f3c9a1e-77aa' >"$BASS_ROOT/proc/cmdline"
  printf 'proc /proc proc rw 0 0\n/dev/nvme0n1p2 /sysroot btrfs rw,relatime,ssd,space_cache=v2,subvolid=5,subvol=/ 0 0\n' >"$BASS_ROOT/proc/mounts"
  : >"$BASS_ROOT/dev/nvme0n1p2"
  [ "${1:-found}" = found ] && ln -s ../../nvme0n1p2 "$BASS_ROOT/dev/disk/by-uuid/0f3c9a1e-77aa"
  return 0
}

@test "initrd report: failed unit, root= and rootflags=, root device, /sysroot, errors, disks, rescue hint" {
  initrd_env
  run "$BASS" report initrd
  [ "$status" -eq 0 ]
  n=0
  for pat in '^BASS BOOT REPORT  code [0-9A-F]\{8\}$' '^Bass .*: stopped inside the initramfs' '^Kernel ' \
    '^Failed: initrd-switch-root.service$' '^Kernel line: root=UUID=0f3c9a1e-77aa rootflags=subvol=/@$' \
    '^Root device: found (nvme0n1p2)$' '^/sysroot: /dev/nvme0n1p2 btrfs subvol=/ - no system there' '^Errors:$' \
"^systemd\[1\]: Failed to switch root: Specified switch root path '/sysroot' does not seem to be an OS tree. os-release file is missing.$" '^Disks: nvme0n1 931.5G  nvme0n1p1 4G vfat  nvme0n1p2 927.5G btrfs$' \
    '^Fix: boot the Bass USB stick, open Konsole, run: bass rescue list' '"root account is locked"'; do
    l="$(grep -n -- "$pat" <<<"$output" | head -1 | cut -d: -f1)"
    [ -n "$l" ] || { echo "missing: $pat"; echo "$output"; return 1; }
    [ "$l" -gt "$n" ] || { echo "out of order: $pat"; echo "$output"; return 1; }
    n="$l"
  done
  # Nothing interactive in the initramfs: no [1]..[4] menu, no findmnt/nvidia-smi.
  [[ "$output" != *"[1] Roll back"* ]]
  ! grep -qE '^(findmnt|nvidia-smi)' "$BASS_TEST_LOG" || false
}

@test "initrd report: a missing root device and an unmounted /sysroot are said plainly" {
  initrd_env missing
  printf 'proc /proc proc rw 0 0\n' >"$BASS_ROOT/proc/mounts"
  run "$BASS" report initrd
  [ "$status" -eq 0 ]
  grep -qx 'Root device: NOT FOUND (no /dev/disk/by-uuid/0f3c9a1e-77aa)' <<<"$output"
  grep -qx '/sysroot: not mounted' <<<"$output"
  echo 'quiet splash' >"$BASS_ROOT/proc/cmdline"
  run "$BASS" report initrd
  grep -qx 'Kernel line: no root= (systemd looks for the root partition itself)' <<<"$output"
}

@test "initrd report: secret-looking kernel words are dropped one by one, root= stays" {
  initrd_env
  echo 'rd.luks.key=/crypto_keyfile.bin root=UUID=0f3c9a1e-77aa rootflags=subvol=/@ cryptkey=rootfs:/k quiet' >"$BASS_ROOT/proc/cmdline"
  run "$BASS" report initrd
  grep -qx 'Kernel line: root=UUID=0f3c9a1e-77aa rootflags=subvol=/@' <<<"$output"
  grep -qx 'Root device: found (nvme0n1p2)' <<<"$output"
  [[ "$output" != *crypto_keyfile* && "$output" != *cryptkey* ]]
  # A root word that itself looks secret is hidden, never reported as "no root=".
  echo 'root=LABEL=my-secret-disk rootflags=subvol=/@' >"$BASS_ROOT/proc/cmdline"
  run "$BASS" report initrd
  grep -qx 'Kernel line: rootflags=subvol=/@ (root= hidden: looks like a secret)' <<<"$output"
  [[ "$output" != *"no root="* && "$output" != *my-secret-disk* ]]
}

@test "initrd report: --screen resets the colours at the end so sulogin's text is plain" {
  command -v script >/dev/null || skip "script (util-linux) not installed"
  initrd_env
  run script -qec "'$BASS' report initrd --screen" /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\033[0;97;40m'* ]]
  [[ "$output" == *$'\033[0m'* ]]
  last="${output##*Photograph this screen.}"
  [[ "$last" == *$'\033[0m'* ]]
}

@test "initrd report: an OS on /sysroot is recognised" {
  initrd_env
  mkdir -p "$BASS_ROOT/sysroot/usr/lib"
  echo 'NAME="Bass"' >"$BASS_ROOT/sysroot/usr/lib/os-release"
  run "$BASS" report initrd
  grep -qx '/sysroot: /dev/nvme0n1p2 btrfs subvol=/ - system found' <<<"$output"
}

@test "initrd report: secrets and noise are filtered and the code is the body's" {
  initrd_env
  run "$BASS" report initrd
  [[ "$output" != *hunter2* ]]
  [[ "$output" != *"ACPI BIOS Error"* ]]
  want="$(tail -n +2 <<<"$output" | sha256sum | cut -c1-8 | tr a-f A-F)"
  [ "$(head -1 <<<"$output")" = "BASS BOOT REPORT  code $want" ]
}

@test "initrd report: --screen sets the terminus font only when it is in the image" {
  initrd_env
  run "$BASS" report initrd --screen
  [ "$status" -eq 0 ]
  ! grep -q '^setfont' "$BASS_TEST_LOG" || false
  mkdir -p "$BASS_ROOT/usr/share/kbd/consolefonts"
  : >"$BASS_ROOT/usr/share/kbd/consolefonts/ter-v24b.psf.gz"
  run "$BASS" report initrd --screen
  [ "$status" -eq 0 ]
  assert_called "setfont ter-v24b"
  run "$BASS" report initrd --bogus
  [ "$status" -eq 2 ]
}

@test "initrd report runs with only the programs the mkinitcpio hook puts in the image" {
  initrd_env
  local ib="$BASS_ROOT/ibin" b bashp
  bashp="$(command -v bash)"
  mkdir -p "$ib"
  # shellcheck disable=SC1090
  mapfile -t bins < <(. "$SETTINGS/$HOOK_REL"; printf '%s\n' "${_bass_report_bins[@]}")
  [ "${#bins[@]}" -gt 5 ]
  for b in "${bins[@]}"; do
    case "$b" in
      journalctl | systemctl | lsblk | setfont)
        printf '#!%s\necho "%s $*" >>"$BASS_TEST_LOG"\n[[ -f "$BASS_STUB_FIXTURES/%s" ]] && printf "%%s\\n" "$(<"$BASS_STUB_FIXTURES/%s")"\nexit 0\n' \
          "$bashp" "$b" "$b" "$b" >"$ib/$b"
        chmod +x "$ib/$b"
        ;;
      *) ln -s "$(command -v "$b")" "$ib/$b" ;;
    esac
  done
  run --separate-stderr /usr/bin/env PATH="$ib" "$ib/bash" "$BASS" report initrd
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"not found"* ]] || { echo "$stderr"; return 1; }
  grep -q '^Failed: initrd-switch-root.service$' <<<"$output"
  grep -q '^Disks: nvme0n1 ' <<<"$output"
  grep -q '^Root device: found (nvme0n1p2)$' <<<"$output"
}

# hook_build: run the install hook's build() with mkinitcpio's add_* functions
# replaced by loggers. BUILDROOT must be set.
hook_build() {
  BUILDROOT="$BUILDROOT" BASS_INITCPIO_TEST_ROOT="$BASS_ROOT" bash -c '
    log() { printf "%s\n" "$*" >>"$BASS_TEST_LOG"; }
    add_binary() { log add_binary "$@"; }
    add_file() { log add_file "$@"; }
    add_dir() { log add_dir "$@"; }
    add_symlink() { log add_symlink "$@"; }
    warning() { log warning "$@"; }
    error() { log error "$@"; }
    msg2() { :; }
    plain() { :; }
    . "$1" && build' _ "$SETTINGS/$HOOK_REL"
}

bass_files_in_root() {
  mkdir -p "$BASS_ROOT/usr/bin" "$BASS_ROOT/usr/lib/bass" "$BASS_ROOT/usr/share/bass/initcpio"
  : >"$BASS_ROOT/usr/bin/bass"
  : >"$BASS_ROOT/usr/lib/bass/common.sh"
  : >"$BASS_ROOT/usr/lib/bass/report.sh"
  : >"$BASS_ROOT/usr/share/bass/initcpio/bass-report.conf"
}

@test "mkinitcpio hook (systemd initramfs): drop-in for emergency and rescue, bass report, its programs; root stays locked" {
  BUILDROOT="$BASS_ROOT/build"
  mkdir -p "$BUILDROOT/usr/lib/systemd/system"
  : >"$BUILDROOT/usr/lib/systemd/system/emergency.service"
  bass_files_in_root
  run hook_build
  [ "$status" -eq 0 ]
  for u in emergency rescue; do
    assert_called "add_file $BASS_ROOT/usr/share/bass/initcpio/bass-report.conf /etc/systemd/system/$u.service.d/bass-report.conf 644"
  done
  assert_called "add_file $BASS_ROOT/usr/bin/bass /usr/bin/bass 755"
  assert_called "add_file $BASS_ROOT/usr/lib/bass/common.sh /usr/lib/bass/common.sh 644"
  assert_called "add_file $BASS_ROOT/usr/lib/bass/report.sh /usr/lib/bass/report.sh 644"
  for b in bash env timeout journalctl systemctl lsblk sha256sum; do assert_called "add_binary $b"; done
  ! grep -q '^warning\|^error' "$BASS_TEST_LOG" || false
  # Font only when installed.
  ! grep -q 'consolefonts' "$BASS_TEST_LOG" || false
  mkdir -p "$BASS_ROOT/usr/share/kbd/consolefonts"
  : >"$BASS_ROOT/usr/share/kbd/consolefonts/ter-v24b.psf.gz"
  run hook_build
  assert_called "add_file $BASS_ROOT/usr/share/kbd/consolefonts/ter-v24b.psf.gz /usr/share/kbd/consolefonts/ter-v24b.psf.gz 644"
  assert_called "add_binary setfont"
  # Never unlocks root or changes the image's accounts.
  ! grep -hv '^[[:space:]]*#' "$SETTINGS/$HOOK_REL" "$SETTINGS/initcpio/bass-report.conf" | grep -qE 'shadow|passwd|sulogin|SYSTEMD_SULOGIN_FORCE' || false
  grep -q '^help()' "$SETTINGS/$HOOK_REL"
}

@test "mkinitcpio hook: a busybox initramfs or a missing bass is skipped with a warning, never an error" {
  BUILDROOT="$BASS_ROOT/build"
  mkdir -p "$BUILDROOT"
  bass_files_in_root
  run hook_build
  [ "$status" -eq 0 ]
  grep -q '^warning .*systemd' "$BASS_TEST_LOG"
  ! grep -q '^add_' "$BASS_TEST_LOG" || false
  : >"$BASS_TEST_LOG"
  mkdir -p "$BUILDROOT/usr/lib/systemd/system"
  : >"$BUILDROOT/usr/lib/systemd/system/emergency.service"
  rm "$BASS_ROOT/usr/lib/bass/report.sh"
  run hook_build
  [ "$status" -eq 0 ]
  grep -q '^warning ' "$BASS_TEST_LOG"
  ! grep -q '^add_' "$BASS_TEST_LOG" || false
}

@test "mkinitcpio hook ignores a stray BASS_ROOT in the environment" {
  BUILDROOT="$BASS_ROOT/build"
  mkdir -p "$BUILDROOT/usr/lib/systemd/system"
  : >"$BUILDROOT/usr/lib/systemd/system/emergency.service"
  bass_files_in_root
  # Only BASS_ROOT points at the files: the hook must look at / and not find them here.
  run env BUILDROOT="$BUILDROOT" bash -c '
    add_file() { echo "add_file $*" >>"$BASS_TEST_LOG"; }
    add_binary() { :; }
    warning() { echo "warning $*" >>"$BASS_TEST_LOG"; }
    . "$1" && build' _ "$SETTINGS/$HOOK_REL"
  [ "$status" -eq 0 ]
  ! grep -qF "$BASS_ROOT/usr" "$BASS_TEST_LOG" || false
}

@test "initramfs drop-in prints the report before sulogin, bounded below the 90 s start timeout" {
  f="$SETTINGS/initcpio/bass-report.conf"
  grep -qx '\[Service\]' "$f"
  line="$(grep '^ExecStartPre=' "$f")"
  [[ "$line" =~ ^ExecStartPre=-/usr/bin/timeout\ -k\ ([0-9]+)\ ([0-9]+)\ /usr/bin/bass\ report\ initrd\ --screen$ ]]
  # Kill-after included, with room left for plymouth quit before the 90 s start timeout.
  [ $((BASH_REMATCH[1] + BASH_REMATCH[2])) -le 30 ]
  ! grep -qE '^(ExecStart|TimeoutStartSec|StandardInput|User)=' "$f" || false
}

@test "initramfs hook, drop-in and HOOKS+=(bass-report) are packaged" {
  [ "$(awk '$1=="initcpio/install/bass-report"{print $2}' "$SETTINGS/files.manifest")" = /usr/lib/initcpio/install/bass-report ]
  [ "$(awk '$1=="initcpio/bass-report.conf"{print $2}' "$SETTINGS/files.manifest")" = /usr/share/bass/initcpio/bass-report.conf ]
  [ "$(awk '$1=="mkinitcpio/90-bass-report.conf"{print $2}' "$SETTINGS/files.manifest")" = /etc/mkinitcpio.conf.d/90-bass-report.conf ]
  grep -qx 'HOOKS+=(bass-report)' "$SETTINGS/mkinitcpio/90-bass-report.conf"
  # bass-post's HOOKS=( parser must not mistake the append for the initramfs type.
  ! grep -q '^HOOKS=' "$SETTINGS/mkinitcpio/90-bass-report.conf" || false
  grep -q "'mkinitcpio'" "$SETTINGS/PKGBUILD"
}

@test "install replay checks that the installed initramfs carries the report" {
  r="$BASS_REPO_DIR/tests/iso/install-replay.sh"
  grep -q 'lsinitcpio' "$r"
  grep -q 'etc/systemd/system/emergency.service.d/bass-report.conf' "$r"
  grep -q 'usr/lib/bass/report.sh' "$r"
}

@test "report.sh and the initramfs hook pass shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$CLI/lib/report.sh" "$SETTINGS/$HOOK_REL"
}
