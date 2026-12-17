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
  ! grep -rqs coolercontrol "$BASS_REPO_DIR"/packages/*/systemd/*.preset "$BASS_REPO_DIR"/packages/*/systemd/*/*.preset || false
  ! grep -rqs coolercontrol "$BASS_REPO_DIR/iso/airootfs/etc/calamares" "$BASS_REPO_DIR/iso/airootfs/etc/systemd" || false
  ! grep -rqs 'modules-load' "$SETTINGS/files.manifest" || false
  grep -qE '^modprobe/bass-it87.conf /usr/lib/modprobe.d/bass-it87.conf 644$' "$SETTINGS/files.manifest"
}

@test "it87 options: resource conflict ignored only for it87, never acpi lax or mitigations" {
  grep -qx 'options it87 ignore_resource_conflict=1' "$SETTINGS/modprobe/bass-it87.conf"
  ! grep -rhv '^[[:space:]]*#' "$BASS_REPO_DIR/packages" | grep -q 'acpi_enforce_resources' || false
  ! grep -rq 'mitigations=off' "$BASS_REPO_DIR/packages"
}

@test "the it87 mirror is the pinned out-of-tree DKMS driver" {
  local p="$BASS_REPO_DIR/packages/aur/it87-dkms-git/PKGBUILD"
  grep -qE '^_commit=[0-9a-f]{40}$' "$p"
  grep -q 'frankcrawford/it87.git#commit=${_commit}' "$p"
  ! grep -q '^pkgver()' "$p" || false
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

# --- Bass Boost switches the fan curve (bass fan link) ------------------------

cc_modes() {
  mkdir -p "$BASS_ROOT/etc/coolercontrol"
  cat >"$BASS_ROOT/etc/coolercontrol/modes.json" <<'JSON'
{"modes":[{"uid":"aaa-111","name":"Quiet","all_device_settings":{}},
          {"uid":"bbb-222","name":"balanced","all_device_settings":{}},
          {"uid":"ccc-333","name":"PERFORMANCE","all_device_settings":{}},
          {"uid":"ddd-444","name":"Gaming","all_device_settings":{}}],
 "order":["aaa-111","bbb-222","ccc-333","ddd-444"],"current_active_mode":null,"previous_active_mode":null}
JSON
  printf '[settings]\napply_on_boot = true\n\n[power_profile_modes]\nperformance = "old-uid"\n\n[devices]\nabc = "x"\n' \
    >"$BASS_ROOT/etc/coolercontrol/config.toml"
}

@test "fan link maps Quiet/Balanced/Performance Modes to the power profiles Bass Boost uses" {
  cc_modes
  run "$BASS" fan link
  [ "$status" -eq 0 ]
  local c="$BASS_ROOT/etc/coolercontrol/config.toml"
  python3 - "$c" <<'PY'
import sys, tomllib
d = tomllib.load(open(sys.argv[1], "rb"))
assert d["power_profile_modes"] == {"power-saver": "aaa-111", "balanced": "bbb-222", "performance": "ccc-333"}, d
assert d["settings"]["apply_on_boot"] is True and d["devices"]["abc"] == "x"
PY
  ! grep -q old-uid "$c" || false
  # the profile Bass Boost sets is the one linked to Performance
  grep -q 'powerprofilesctl set performance' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
  run "$BASS" fan status --json
  echo "$output" | jq -e '.boost_link == true'
}

@test "fan link stops and restarts the daemon only if it was running" {
  cc_modes
  run "$BASS" fan link
  assert_called "systemctl stop coolercontrold.service"
  assert_called "systemctl start coolercontrold.service"
  : >"$BASS_TEST_LOG"
  echo "3 is-active*" >"$FX/systemctl.rc"
  run "$BASS" fan link
  [ "$status" -eq 0 ]
  ! grep -qE 'systemctl (stop|start) coolercontrold' "$BASS_TEST_LOG"
}

@test "fan link without a Performance Mode exits 3 and changes nothing" {
  cc_modes
  sed -i 's/"PERFORMANCE"/"Loud"/' "$BASS_ROOT/etc/coolercontrol/modes.json"
  cp "$BASS_ROOT/etc/coolercontrol/config.toml" "$BASS_ROOT/before"
  run "$BASS" fan link
  [ "$status" -eq 3 ]
  cmp "$BASS_ROOT/before" "$BASS_ROOT/etc/coolercontrol/config.toml"
  rm -rf "$BASS_ROOT/etc/coolercontrol"
  run "$BASS" fan link
  [ "$status" -eq 3 ]
}

@test "fan link with no config.toml yet creates the table" {
  cc_modes
  rm "$BASS_ROOT/etc/coolercontrol/config.toml"
  run "$BASS" fan link
  [ "$status" -eq 0 ]
  python3 -c 'import sys,tomllib; assert tomllib.load(open(sys.argv[1],"rb"))["power_profile_modes"]["performance"] == "ccc-333"' \
    "$BASS_ROOT/etc/coolercontrol/config.toml"
}

@test "fan link refuses odd Mode ids" {
  cc_modes
  sed -i 's/"ccc-333"/"x\\"; rm -rf \/"/' "$BASS_ROOT/etc/coolercontrol/modes.json"
  run "$BASS" fan link
  [ "$status" -eq 1 ]
  ! grep -q 'rm -rf' "$BASS_ROOT/etc/coolercontrol/config.toml"
}
