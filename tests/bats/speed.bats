load helpers

# 1.4 Task 12: bass speed status [--json], the Speed page's "While you play"
# lines. Read-only: it collects what Tasks 4-7 and 10 built and changes nothing.

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export XDG_RUNTIME_DIR=/run/user/1000
  export HOME=/home/tester
  unset XDG_STATE_HOME XDG_CONFIG_HOME XDG_CACHE_HOME DRM_INFO_JSON BASS_SPEED_WAIT __GL_SHADER_DISK_CACHE_SIZE
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  # coolercontrold (and every other unit) inactive unless a test says so
  echo "3 is-active*" >"$FX/systemctl.rc"
  LINE="$BASS_ROOT/home/tester/.local/state/bass/net-line"
  CONF="$BASS_ROOT/home/tester/.config/bass/bass.conf"
  NV="$BASS_ROOT/home/tester/.cache/nvidia"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

# speed: run bass speed status --json, keep the JSON in $out
speed() {
  run "$BASS" speed status --json
  [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
  out="$output"
}
# item <id> <field>: one field of one item
item() { echo "$out" | jq -r --arg id "$1" ".items[] | select(.id == \$id) | .$2"; }
# is <id> <on> <text>: the item's on and exact text
is() {
  [ "$(item "$1" on)" = "$2" ] || { echo "$1 on: $(item "$1" on), want $2" >&2; return 1; }
  [ "$(item "$1" text)" = "$3" ] || { echo "$1 text: $(item "$1" text)" >&2; echo "     want: $3" >&2; return 1; }
}
conf() { mkdir -p "${CONF%/*}"; echo "$1" >>"$CONF"; }
sched_ext() {
  mkdir -p "$BASS_ROOT/sys/kernel/sched_ext" "$BASS_ROOT/usr/bin"
  echo disabled >"$BASS_ROOT/sys/kernel/sched_ext/state"
  printf '#!/bin/sh\n' >"$BASS_ROOT/usr/bin/scx_lavd"
  chmod +x "$BASS_ROOT/usr/bin/scx_lavd"
}
wired() {
  local d="$BASS_ROOT/sys/class/net/$1"
  mkdir -p "$d/device"
  echo 1 >"$d/type"
  echo 1 >"$d/carrier"
}
# measured [loaded_down] [loaded_up]: a stored line (idle 11 ms)
measured() {
  mkdir -p "${LINE%/*}"
  printf 'DOWN_KBIT=940000\nUP_KBIT=45000\nIDLE_MS=11\nLOADED_DOWN_MS=%s\nLOADED_UP_MS=%s\nDATE=1797552000\nLINK_MBPS=1000\n' \
    "${1:-49}" "${2:-15}" >"$LINE"
}
# nodrm: a PATH without the drm_info stub
nodrm() {
  local d="$BASS_ROOT/stubs-nodrm" f
  mkdir -p "$d"
  for f in "$BASS_REPO_DIR"/tests/stubs/*; do
    [ "${f##*/}" = drm_info ] || ln -s "$f" "$d/"
  done
  export PATH="$d:${PATH//$BASS_REPO_DIR\/tests\/stubs:/}"
}

@test "speed status --json: the items in order, with the Speed page's fields" {
  speed
  [ "$(echo "$out" | jq -r '[.items[].id] | join(" ")')" = "sched gpu_lock tearing background ping fans shader" ]
  echo "$out" | jq -e '.items | all(.[]; (.on | type) == "boolean" and (.text | type) == "string" and (keys == ["id", "on", "text"]))'
  echo "$out" | jq -e '(.tearing_supported | IN("yes", "no", "unknown")) and (.shader_bytes | type) == "number" and (.shader_note | type) == "boolean"'
  echo "$out" | jq -e 'keys == ["items", "shader_bytes", "shader_note", "tearing_supported"]'
}

@test "plain speed status prints one line per item" {
  run "$BASS" speed status
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 7 ]
  [ "${lines[1]}" = "Steady GPU clocks: on while you play competitive games" ]
  [ "${lines[3]}" = "Background tasks: paused while you play" ]
}

@test "bass speed rejects other actions and unknown flags" {
  run "$BASS" speed
  [ "$status" -eq 2 ]
  run "$BASS" speed on
  [ "$status" -eq 2 ]
  run "$BASS" speed status --fast
  [ "$status" -eq 2 ]
}

# ---- scheduler, GPU clocks, background ----------------------------------------

@test "sched: sched_ext and scx_lavd present -> on while you play" {
  sched_ext
  speed
  is sched true "Gaming scheduler: on while you play"
}

@test "sched: no sched_ext in the kernel -> not available" {
  speed
  is sched false "Gaming scheduler: not available on this kernel"
}

@test "sched: sched_ext without scx_lavd -> not available" {
  sched_ext
  rm "$BASS_ROOT/usr/bin/scx_lavd"
  speed
  is sched false "Gaming scheduler: not available on this kernel"
}

@test "sched: the owner's own scheduler runs (no Bass record) -> grey, left alone" {
  sched_ext
  echo enabled >"$BASS_ROOT/sys/kernel/sched_ext/state"
  speed
  is sched false "Gaming scheduler: another scheduler is running; Bass leaves it alone"
  rm "$BASS_ROOT/usr/bin/scx_lavd"
  speed
  is sched false "Gaming scheduler: another scheduler is running; Bass leaves it alone"
}

@test "sched: Bass's own scx_lavd runs (record /run/bass/sched) -> on while you play" {
  sched_ext
  echo enabled >"$BASS_ROOT/sys/kernel/sched_ext/state"
  mkdir -p "$BASS_ROOT/run/bass"
  echo bass-scx >"$BASS_ROOT/run/bass/sched"
  speed
  is sched true "Gaming scheduler: on while you play"
}

@test "gpu_lock and background have one text each" {
  speed
  is gpu_lock true "Steady GPU clocks: on while you play competitive games"
  is background true "Background tasks: paused while you play"
}

# ---- tearing --------------------------------------------------------------------

@test "tearing: the driver has async flips -> allowed for competitive games" {
  speed
  is tearing true "Tearing allowed: competitive games (lowest latency)"
  [ "$(echo "$out" | jq -r .tearing_supported)" = yes ]
}

@test "tearing: unknown (no drm_info) acts like yes" {
  nodrm
  speed
  is tearing true "Tearing allowed: competitive games (lowest latency)"
  [ "$(echo "$out" | jq -r .tearing_supported)" = unknown ]
}

@test "tearing: driver without async flips -> speed status says not supported" {
  export DRM_INFO_JSON="$BASS_REPO_DIR/tests/stubs/fixtures/drm_info-noasync.json"
  speed
  is tearing false "Tearing isn't supported by the graphics driver yet"
  [ "$(echo "$out" | jq -r .tearing_supported)" = no ]
}

# ---- ping stabiliser (the sentence is net.sh's _net_shape_text) -----------------

@test "ping: measured, ping rises under load -> on while you play" {
  wired enp5s0
  measured 49 15
  speed
  is ping true "Ping stabiliser: on while you play (download)"
}

@test "ping: shaping now -> on now" {
  wired enp5s0
  measured 49 49
  mkdir -p "$BASS_ROOT/run/bass"
  printf 'NIC=enp5s0\nUP=42750\nDOWN=893000\n' >"$BASS_ROOT/run/bass/net-shape"
  speed
  is ping true "Ping stabiliser: on now (download and upload)"
}

@test "ping: the line keeps ping low -> not needed, grey" {
  wired enp5s0
  measured 13 12
  speed
  is ping false "Ping stabiliser: not needed (your ping stays low under load)"
}

@test "ping: not measured yet -> grey" {
  wired enp5s0
  speed
  is ping false "Ping stabiliser: line not measured yet"
}

@test "ping: NET_SHAPE=off -> off, grey" {
  wired enp5s0
  measured 49 15
  conf NET_SHAPE=off
  speed
  is ping false "Ping stabiliser: off"
}

@test "no wired link -> ping item grey with \"No wired network link\"" {
  measured 49 15
  speed
  is ping false "Ping stabiliser: No wired network link"
}

@test "ping: the text is the one net shape status shows (one owner)" {
  wired enp5s0
  measured 49 15
  speed
  [ "$(item ping text)" = "$("$BASS" net shape status --json | jq -r .text)" ]
  ! grep -q 'Ping stabiliser' "$BASS_LIB/speed.sh" || false
}

# ---- fans -----------------------------------------------------------------------

@test "fans: ready -> case fans ramp earlier" {
  speed
  is fans true "Fans: case fans ramp earlier while you play"
}

@test "fans: CoolerControl active -> it decides" {
  echo "0 is-active --quiet coolercontrold.service" >"$FX/systemctl.rc"
  echo "3 is-active*" >>"$FX/systemctl.rc"
  speed
  is fans false "Fans: CoolerControl decides (bass fan link)"
}

@test "fans: FAN_GAME=off -> BIOS curve, switched off" {
  conf FAN_GAME=off
  speed
  is fans false "Fans: BIOS curve (Bass fan profile switched off)"
}

@test "fans: the last fan check failed -> BIOS curve (fan check failed)" {
  mkdir -p "$BASS_ROOT/run/bass"
  echo "no it8688 fan chip found" >"$BASS_ROOT/run/bass/fan-game-failed"
  speed
  is fans false "Fans: BIOS curve (fan check failed)"
}

# ---- shader cache -----------------------------------------------------------------

@test "shader: 3.2 GB of 12 GB, no note" {
  mkdir -p "$NV"
  truncate -s 3435973837 "$NV/cache.bin"
  speed
  is shader true "Shader cache: 3.2 GB of 12 GB"
  [ "$(echo "$out" | jq -r .shader_bytes)" = 3435973837 ]
  [ "$(echo "$out" | jq -r .shader_note)" = false ]
}

@test "shader: above 20 GiB -> shader_note true" {
  mkdir -p "$NV"
  truncate -s 21474836481 "$NV/cache.bin"
  speed
  is shader true "Shader cache: 20 GB (NVIDIA's own limit is 12 GB per cache)"
  [ "$(echo "$out" | jq -r .shader_note)" = true ]
}

@test "shader: exactly at the 12 GB limit -> the plan's text; one byte over -> the limit note" {
  mkdir -p "$NV"
  truncate -s 12884901888 "$NV/cache.bin"
  speed
  is shader true "Shader cache: 12 GB of 12 GB"
  truncate -s 12884901889 "$NV/cache.bin"
  speed
  is shader true "Shader cache: 12 GB (NVIDIA's own limit is 12 GB per cache)"
  [ "$(echo "$out" | jq -r .shader_note)" = false ]
}

@test "shader: exactly 20 GiB -> no note" {
  mkdir -p "$NV"
  truncate -s 21474836480 "$NV/cache.bin"
  speed
  [ "$(echo "$out" | jq -r .shader_note)" = false ]
}

@test "shader: under 1 GB in MB; empty is 0 MB" {
  speed
  is shader true "Shader cache: 0 MB of 12 GB"
  [ "$(echo "$out" | jq -r .shader_bytes)" = 0 ]
  mkdir -p "$NV"
  truncate -s 314572800 "$NV/cache.bin"
  speed
  is shader true "Shader cache: 300 MB of 12 GB"
}

@test "shader: the limit follows __GL_SHADER_DISK_CACHE_SIZE when set" {
  export __GL_SHADER_DISK_CACHE_SIZE=21474836480
  speed
  is shader true "Shader cache: 0 MB of 20 GB"
  export __GL_SHADER_DISK_CACHE_SIZE=junk
  speed
  is shader true "Shader cache: 0 MB of 12 GB"
}

# ---- read-only, never hangs ---------------------------------------------------------

@test "speed status changes nothing: no pkexec, no bass-root, no unit started or stopped" {
  sched_ext
  wired enp5s0
  measured 49 15
  speed
  ! grep -qE '^(pkexec|bass-root|systemd-run|nvidia-smi|tc|ip|modprobe|ratbagd|piper)( |$)' "$BASS_TEST_LOG" || false
  ! grep -qE '^systemctl .*(start|stop|enable|disable|restart|kill)' "$BASS_TEST_LOG" || false
  ! grep -qE '^qdbus6' "$BASS_TEST_LOG" || false
  ! grep -q ratbag "$BASS_TEST_LOG" || false
  [ ! -e "$BASS_ROOT/run/bass" ]
}

@test "hanging checks are cut off, all three at once: drm_info, fans (systemctl) and shader (du)" {
  local d="$BASS_ROOT/hang" t0 ms
  mkdir -p "$d" "$NV"
  truncate -s 1000 "$NV/cache.bin"
  printf '#!/bin/sh\nsleep 30\n' >"$d/systemctl"
  printf '#!/bin/sh\nsleep 30\n' >"$d/du"
  printf '#!/bin/sh\nsleep 30\n' >"$d/drm_info"
  chmod +x "$d/systemctl" "$d/du" "$d/drm_info"
  export PATH="$d:$PATH" BASS_SPEED_WAIT=1
  t0="$(date +%s%N)"
  speed
  ms=$((($(date +%s%N) - t0) / 1000000))
  # one bound, not three after another (that would be over 3000 ms)
  [ "$ms" -lt 2500 ] || { echo "took $ms ms" >&2; return 1; }
  is tearing true "Tearing allowed: competitive games (lowest latency)"
  [ "$(echo "$out" | jq -r .tearing_supported)" = unknown ]
  [ ! -e "$BASS_ROOT/run/user/1000/bass/tearing-supported" ]
  is fans false "Fans: not known right now (the fan check did not answer in time)"
  is shader false "Shader cache: size not known right now"
  [ "$(echo "$out" | jq -r .shader_bytes)" = 0 ]
  [ "$(echo "$out" | jq -r .shader_note)" = false ]
}

@test "a hanging drm_info alone is cut off at BASS_SPEED_WAIT" {
  local d="$BASS_ROOT/hang" t0 ms
  mkdir -p "$d"
  printf '#!/bin/sh\nsleep 30\n' >"$d/drm_info"
  chmod +x "$d/drm_info"
  export PATH="$d:$PATH" BASS_SPEED_WAIT=1
  t0="$(date +%s%N)"
  speed
  ms=$((($(date +%s%N) - t0) / 1000000))
  [ "$ms" -lt 2500 ] || { echo "took $ms ms" >&2; return 1; }
  [ "$(echo "$out" | jq -r .tearing_supported)" = unknown ]
  is fans true "Fans: case fans ramp earlier while you play"
}

# ---- packaging --------------------------------------------------------------------

@test "zsh completion knows bass speed status" {
  local c="$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
  grep -qE '^modules=\(.*\bspeed\b' "$c"
  grep -qF 'speed "status"' "$c"
}

@test "speed.sh passes shellcheck" {
  shellcheck -x "$BASS_LIB/speed.sh"
}
