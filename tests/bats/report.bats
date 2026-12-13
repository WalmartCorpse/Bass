load helpers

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
  ! grep -q 'first-noise-line-0001' "$OUT"
  ! awk 'length($0) > 100' "$OUT" | grep -q .
}

@test "duplicates and known-noisy sources are dropped" {
  collect
  [ "$(grep -c 'duplicate-me' "$OUT")" -eq 1 ]
  ! grep -q 'ACPI BIOS Error' "$OUT"
}

@test "secret lines are never included in the report, the full log or the QR payload" {
  collect
  "$BASS" report payload --file "$OUT" >"$BASS_ROOT/payload"
  base64 -d "$BASS_ROOT/payload" | gunzip >"$BASS_ROOT/decoded"
  [ -s "$BASS_ROOT/decoded" ]
  grep -q 'final-error-line' "$BASS_ROOT/decoded"
  for f in "$OUT" "$OUT.full" "$BASS_ROOT/decoded" "$BASS_ROOT/payload"; do
    for s in hunter2 'password=x' 'token=abc' 'wpa key' 'psk=' 'passwd' 'secret' 'Authorization' 'Cookie' 'SuperSecretKey'; do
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
  ! grep -q '^journalctl' "$BASS_TEST_LOG"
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
  ! grep -q 'snapshot restore' "$BASS_TEST_LOG"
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
  ! grep -q '^setfont' "$BASS_TEST_LOG"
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
  ! grep -q '^\[Install\]' "$o"
  grep -q 'ExecStart=.*bass report boot-ok' "$o"
  grep -q '^OnUnitInactiveSec=' "$SETTINGS/systemd/bass-boot-ok.timer"
  grep -qx 'WantedBy=timers.target' "$SETTINGS/systemd/bass-boot-ok.timer"
}

@test "emergency and rescue drop-ins run the report then keep the normal shell" {
  for u in emergency rescue; do
    f="$SETTINGS/systemd/$u.service.d/bass.conf"
    grep -qx '\[Service\]' "$f"
    grep -qx 'ExecStartPre=-/usr/lib/bass/bass-bootreport --mode emergency' "$f"
    ! grep -q '^ExecStart=' "$f"
  done
}

@test "display-manager failure shows the report on tty2 via a template unit, never tty1" {
  f="$SETTINGS/systemd/display-manager.service.d/bass-onfailure.conf"
  grep -qx 'OnFailure=bass-bootreport@tty2.service' "$f"
  t="$CLI/systemd/bass-bootreport@.service"
  grep -q 'ExecStart=/usr/lib/bass/bass-bootreport --mode dm --tty %I' "$t"
  grep -q 'Conflicts=.*getty@%i.service' "$t"
  grep -q 'TTYPath=/dev/%I' "$t"
  ! grep -q 'tty1' "$t" "$f"
}

@test "presets enable the boot markers; packaging installs everything" {
  grep -qx 'enable bass-boot-begin.service' "$SETTINGS/systemd/81-bass-settings.preset"
  grep -qx 'enable bass-boot-ok.timer' "$SETTINGS/systemd/81-bass-settings.preset"
  grep -q 'systemctl preset .*bass-boot-begin.service' "$SETTINGS/bass-settings.install"
  grep -q 'bass-bootreport@.service' "$CLI/PKGBUILD"
  grep -q 'libexec/bass-bootreport' "$CLI/PKGBUILD"
  grep -q "'terminus-font'" "$CLI/PKGBUILD"
  grep -q "'libqrencode'\|'qrencode'" "$CLI/PKGBUILD"
  grep -qx 'd /var/lib/bass/reports 0755 root root -' "$CLI/tmpfiles/bass.conf"
  [ -x "$CLI/libexec/bass-bootreport" ]
  for p in systemd/bass-boot-begin.service systemd/bass-boot-ok.service systemd/bass-boot-ok.timer \
    systemd/emergency.service.d/bass.conf systemd/rescue.service.d/bass.conf \
    systemd/display-manager.service.d/bass-onfailure.conf; do
    grep -q "^$p " "$SETTINGS/files.manifest"
  done
}

@test "journald keeps the journal on disk so boot -1 can be read" {
  grep -qx 'Storage=persistent' "$SETTINGS/journald/bass-persistent.conf"
  grep -q '^journald/bass-persistent.conf /usr/lib/systemd/journald.conf.d/' "$SETTINGS/files.manifest"
}
