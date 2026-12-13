load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export HOME=/home/tester
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  LOADF="$BASS_ROOT/etc/modules-load.d/bass-it87.conf"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

@test "fan control is off by default: no preset enables coolercontrold, it87 not autoloaded" {
  ! grep -rqs coolercontrol "$BASS_REPO_DIR"/packages/*/systemd/*.preset "$BASS_REPO_DIR"/packages/*/systemd/*/*.preset
  ! grep -rqs coolercontrol "$BASS_REPO_DIR/iso/airootfs/etc/calamares" "$BASS_REPO_DIR/iso/airootfs/etc/systemd"
  ! grep -rqs 'modules-load' "$SETTINGS/files.manifest"
  grep -qE '^modprobe/bass-it87.conf /usr/lib/modprobe.d/bass-it87.conf 644$' "$SETTINGS/files.manifest"
}

@test "it87 options: resource conflict ignored only for it87, never acpi lax or mitigations" {
  grep -qx 'options it87 ignore_resource_conflict=1' "$SETTINGS/modprobe/bass-it87.conf"
  ! grep -rq 'acpi_enforce_resources' "$BASS_REPO_DIR/packages"
  ! grep -rq 'mitigations=off' "$BASS_REPO_DIR/packages"
}

@test "the it87 mirror is the pinned out-of-tree DKMS driver" {
  local p="$BASS_REPO_DIR/packages/aur/it87-dkms-git/PKGBUILD"
  grep -qE '^_commit=[0-9a-f]{40}$' "$p"
  grep -q 'frankcrawford/it87.git#commit=${_commit}' "$p"
  ! grep -q '^pkgver()' "$p"
  grep -qx "depends=('dkms')" "$p"
}

@test "fan on loads it87 now and at boot and enables coolercontrold" {
  run "$BASS" fan on
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root fan-on"
  grep -qx it87 "$LOADF"
  assert_called "modprobe it87"
  assert_called "systemctl enable --now coolercontrold.service"
}

@test "fan on without the driver still enables CoolerControl" {
  echo "1 it87" >"$FX/modprobe.rc"
  run "$BASS" fan on
  [ "$status" -eq 0 ]
  assert_called "systemctl enable --now coolercontrold.service"
}

@test "fan off hands the fans back to the BIOS and is idempotent" {
  "$BASS" fan on
  run "$BASS" fan off
  [ "$status" -eq 0 ]
  assert_called "systemctl disable --now coolercontrold.service"
  [ ! -e "$LOADF" ]
  echo "5 *" >"$FX/systemctl.rc"
  run "$BASS" fan off
  [ "$status" -eq 0 ]
}

@test "fan status reports JSON" {
  printf '1 is-enabled*\n3 is-active*\n' >"$FX/systemctl.rc"
  run "$BASS" fan status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.control == false and .daemon == false and .driver == false'
  rm "$FX/systemctl.rc"
  mkdir -p "$BASS_ROOT/sys/module/it87"
  run "$BASS" fan status --json
  echo "$output" | jq -e '.control == true and .daemon == true and .driver == true'
}

@test "fan.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/fan.sh"
}
