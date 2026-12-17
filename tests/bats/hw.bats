load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  mkdir -p "$BASS_ROOT/sys/devices/system/cpu/amd_pstate"
  echo active >"$BASS_ROOT/sys/devices/system/cpu/amd_pstate/status"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

dimms() { # dimms <rated> <configured>
  local i
  for i in 1 2; do
    printf 'Memory Device\n\tSize: 16 GB\n\tType: DDR4\n\tSpeed: %s MT/s\n\tPart Number: KIT\n\tConfigured Memory Speed: %s MT/s\n\n' "$1" "$2"
  done
  printf 'Memory Device\n\tSize: No Module Installed\n\tSpeed: Unknown\n\n'
}

bar() { printf '==============NVSMI LOG==============\n    FB Memory Usage\n        Total                             : 12282 MiB\n    BAR1 Memory Usage\n        Total                             : %s MiB\n        Used                              : 5 MiB\n' "$1"; }

@test "XMP off: configured below the module's speed is flagged with the B550I BIOS steps" {
  dimms 3600 2133 >"$FX/dmidecode"
  bar 16384 >"$FX/nvidia-smi"
  run "$BASS" hw check --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ram == {"status":"low","configured_mts":2133,"rated_mts":3600,"modules":2}'
  echo "$output" | jq -e '.rebar.status == "on" and .amd_pstate == "active"'
  assert_called "pkexec-direct /usr/lib/bass/bass-root hw-memory"
  run "$BASS" hw check
  [[ "$output" == *"Tweaker > Extreme Memory Profile (X.M.P.) > Profile1"* ]]
}

@test "JEDEC speed reported as both values still asks to check XMP" {
  dimms 2666 2666 >"$FX/dmidecode"
  run "$BASS" hw check --json
  echo "$output" | jq -e '.ram.status == "check"'
}

@test "rated speed reached is ok; small BAR1 means Resizable BAR is off" {
  dimms 3600 3600 >"$FX/dmidecode"
  bar 256 >"$FX/nvidia-smi"
  run "$BASS" hw check --json
  echo "$output" | jq -e '.ram.status == "ok" and .rebar == {"status":"off","bar1_mib":256}'
  run "$BASS" hw check
  [[ "$output" == *"Above 4G Decoding: Enabled, Re-Size BAR Support: Auto"* ]]
}

@test "missing tools give unknown, never an error" {
  echo "1 *" >"$FX/dmidecode.rc"
  echo "9 *" >"$FX/nvidia-smi.rc"
  rm "$BASS_ROOT/sys/devices/system/cpu/amd_pstate/status"
  run "$BASS" hw check --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ram.status == "unknown" and .rebar.status == "unknown" and .amd_pstate == "unknown"'
}

@test "hw check never writes BIOS or firmware settings" {
  ! grep -qE 'efivar|fwupd|flashrom|/sys/firmware/efi/efivars/.*>' "$BASS_REPO_DIR/packages/bass-cli/lib/hw.sh" || false
  grep -q 'dmidecode -t memory' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
}

@test "hw.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/hw.sh"
}

@test "dmidecode 3.x extra Size lines do not count as modules" {
  printf 'Memory Device\n\tSize: 16 GB\n\tSpeed: 3600 MT/s\n\tConfigured Memory Speed: 3600 MT/s\n\tNon-Volatile Size: None\n\tVolatile Size: 16 GB\n\tCache Size: None\n\tLogical Size: None\n' >"$FX/dmidecode"
  run "$BASS" hw check --json
  echo "$output" | jq -e '.ram.modules == 1'
}
