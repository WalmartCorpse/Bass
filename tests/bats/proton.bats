#!/usr/bin/env bats
# Proton fallback (lib/game-proton.sh, bin/bass-game): PROTON_RUN swaps the
# Proton tool for one launch, and a crash on start is retried once with
# another tool.
load helpers

setup() {
  setup_bass_env
  GAME="$BASS_REPO_DIR/packages/bass-cli/bin/bass-game"
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME SteamAppId SteamGameId PROTON_RUN
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  export BASS_PF_WINDOW=2
  STEAM="$BASS_ROOT/home/tester/.local/share/Steam"
  mkdir -p "$STEAM/steamapps/common" "$STEAM/config"
  printf '"AppState"\n{\n\t"appid"\t\t"1422450"\n\t"name"\t\t"Deadlock"\n}\n' >"$STEAM/steamapps/appmanifest_1422450.acf"
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/steam-config.vdf" "$STEAM/config/config.vdf"
  AUTO="$BASS_ROOT/home/tester/.local/state/bass/games/1422450.auto"
  # the Steam Linux Runtime (sniper): runs the command after --
  SLR="$STEAM/steamapps/common/SteamLinuxRuntime_sniper"
  mkdir -p "$SLR"
  cat >"$SLR/_v2-entry-point" <<'SH'
#!/usr/bin/env bash
while [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done
shift
exec "$@"
SH
  chmod +x "$SLR/_v2-entry-point"
  GE="$STEAM/compatibilitytools.d/GE-Proton10-25"
  GESYS="$BASS_ROOT/usr/share/steam/compatibilitytools.d/proton-ge-custom"
  GEOLD="$STEAM/compatibilitytools.d/GE-Proton9-20"
  EXP="$STEAM/steamapps/common/Proton - Experimental"
  P9="$STEAM/steamapps/common/Proton 9.0 (Beta)"
  make_tool "$GE" 1765000000 GE-Proton10-25 1628350
  make_tool "$GESYS" 1766000000 GE-Proton10-26 1628350
  make_tool "$GEOLD" 1700000000 GE-Proton9-20 1628350
  make_tool "$EXP" 1765500000 experimental-10.0-20261201 1628350
  make_tool "$P9" 1760000000 proton-9.0-4 1628350
  mkdir -p "$BASS_ROOT/game"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

# make_tool <dir> <timestamp> <name> <require_tool_appid>: a fake Proton.
# Its proton logs "proton <basename> <args> TOOLS=<STEAM_COMPAT_TOOL_PATHS>",
# then sleeps and exits as $FX/rc-<basename> says ("<sleep> <rc>"; default:
# $FAKE_RC, no sleep). It touches $FX/started-<basename> when it starts.
make_tool() {
  mkdir -p "$1"
  printf '%s %s\n' "$2" "$3" >"$1/version"
  printf '"manifest"\n{\n  "version" "2"\n  "commandline" "/proton %%verb%%"\n  "require_tool_appid" "%s"\n  "use_sessions" "1"\n}\n' "$4" >"$1/toolmanifest.vdf"
  cat >"$1/proton" <<SH
#!/usr/bin/env bash
b="\$(basename "\$(dirname "\$0")")"
printf 'proton %s %s TOOLS=%s\n' "\$b" "\$*" "\$STEAM_COMPAT_TOOL_PATHS" >>"$BASS_TEST_LOG"
: >"$FX/started-\$b"
s=0 r="\${FAKE_RC:-0}"
[ -f "$FX/rc-\$b" ] && read -r s r <"$FX/rc-\$b"
trap 'echo "proton \$b stopped" >>"$BASS_TEST_LOG"; exit \${TERM_RC:-143}' TERM
sleep "\$s" & wait \$!
[ -f "$AUTO" ] && sed 's/^/during: /' "$AUTO" >>"$BASS_TEST_LOG"
exit "\$r"
SH
  chmod +x "$1/proton"
}

# tool_rc <dir> <sleep> <rc>
tool_rc() { printf '%s %s\n' "$2" "$3" >"$FX/rc-$(basename "$1")"; }

# play <tool dir> [game args]: run bass-game for Deadlock through the runtime
# and that Proton, as Steam's %command% would.
play() {
  local t="$1"
  shift
  SteamAppId=1422450 STEAM_COMPAT_TOOL_PATHS="$t:$SLR" run "$GAME" \
    "$SLR/_v2-entry-point" --verb=waitforexitandrun -- "$t/proton" waitforexitandrun "$BASS_ROOT/game/Game.exe" "$@"
}

# notified: the notify-send lines (they are sent in the background)
notified() {
  for _ in $(seq 30); do grep -q '^notify-send' "$BASS_TEST_LOG" && break; sleep 0.1; done
  grep '^notify-send' "$BASS_TEST_LOG" || true
}

# lib '<code>' [_ args...]: source common.sh, game.sh and game-proton.sh, then
# run the code with the args as $1...
lib() {
  local code="$1"
  shift
  bash -c 'source "$1/packages/bass-cli/lib/common.sh" && source "$1/packages/bass-cli/lib/game.sh" &&
    source "$1/packages/bass-cli/lib/game-proton.sh" || exit 99
    c="$2"; shift 2; [ "${1:-}" = _ ] && shift
    eval "$c"' _ "$BASS_REPO_DIR" "$code" "$@"
}

calls() { grep -E "^(bass boost|proton [^ ]+( [^ ]+)* waitfor)" "$BASS_TEST_LOG" | sed -E "s/^(proton .*) waitforexitandrun .*/\1/" | tr "\n" "|"; }

# --- the library ---

@test "bass_proton_innermost is the first entry of STEAM_COMPAT_TOOL_PATHS" {
  STEAM_COMPAT_TOOL_PATHS="$EXP:$SLR" run lib 'bass_proton_innermost'
  [ "$status" -eq 0 ]
  [ "$output" = "$EXP" ]
  STEAM_COMPAT_TOOL_PATHS="" run lib 'bass_proton_innermost'
  [ "$status" -eq 1 ]
}

@test "bass_proton_tools lists every installed tool with timestamp, name and runtime" {
  mkdir -p "$STEAM/compatibilitytools.d/broken" # no proton, version or manifest
  run lib 'bass_proton_tools | sort'
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | wc -l)" -eq 5 ]
  echo "$output" | grep -qxF "$GE"$'\t1765000000\tGE-Proton10-25\t1628350'
  echo "$output" | grep -qxF "$GESYS"$'\t1766000000\tGE-Proton10-26\t1628350'
  echo "$output" | grep -qxF "$EXP"$'\t1765500000\texperimental-10.0-20261201\t1628350'
  echo "$output" | grep -qxF "$P9"$'\t1760000000\tproton-9.0-4\t1628350'
  ! echo "$output" | grep -q broken || false
}

@test "bass_proton_label: Proton-GE for GE, else the folder name with ' - ' as one space" {
  run lib 'bass_proton_label "$1"; bass_proton_label "$2"; bass_proton_label "$3"; bass_proton_label "$4"' _ "$GE" "$GESYS" "$EXP" "$P9"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'Proton-GE\nProton-GE\nProton Experimental\nProton 9.0 (Beta)')" ]
}

@test "bass_proton_fallback_for: GE -> Proton - Experimental, Valve -> the newest GE" {
  run lib 'bass_proton_fallback_for "$1"' _ "$GE"
  [ "$status" -eq 0 ]
  [ "$output" = "$EXP" ]
  run lib 'bass_proton_fallback_for "$1"' _ "$P9"
  [ "$status" -eq 0 ]
  [ "$output" = "$GESYS" ]
  # Experimental itself is Valve's: its fallback is the newest GE
  run lib 'bass_proton_fallback_for "$1"' _ "$EXP"
  [ "$status" -eq 0 ]
  [ "$output" = "$GESYS" ]
}

@test "an older tool or a different require_tool_appid is never used" {
  # Experimental older than the GE that failed: no fallback
  make_tool "$EXP" 1764000000 experimental-old 1628350
  run lib 'bass_proton_fallback_for "$1"' _ "$GE"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  # Experimental on another runtime: no fallback
  make_tool "$EXP" 1765500000 experimental-10.0-20261201 1391110
  run lib 'bass_proton_fallback_for "$1"' _ "$GE"
  [ "$status" -eq 1 ]
  # Valve: the newest GE needs another runtime, so the next newest that fits
  make_tool "$GESYS" 1766000000 GE-Proton10-26 1391110
  run lib 'bass_proton_fallback_for "$1"' _ "$P9"
  [ "$status" -eq 0 ]
  [ "$output" = "$GE" ]
  # every GE older than the Valve tool that failed: none
  make_tool "$P9" 1767000000 proton-9.0-9 1628350
  run lib 'bass_proton_fallback_for "$1"' _ "$P9"
  [ "$status" -eq 1 ]
  # and the whole launch: the crash is not retried with an older tool
  make_tool "$EXP" 1764000000 experimental-old 1628350
  tool_rc "$GE" 0 1
  play "$GE"
  [ "$status" -eq 1 ]
  [ "$(calls)" = "bass boost on --game --sched|proton GE-Proton10-25|bass boost off|" ]
}

@test "bass_proton_crashed: non-zero within the window and not stopped" {
  run lib 'bass_proton_crashed 1 0 0 && bass_proton_crashed 139 1 0 && bass_proton_crashed 5 1 0'
  [ "$status" -eq 0 ]
  run lib 'bass_proton_crashed 0 0 0'
  [ "$status" -eq 1 ]
  run lib 'bass_proton_crashed 143 0 0'
  [ "$status" -eq 1 ]
  run lib 'bass_proton_crashed 137 0 0'
  [ "$status" -eq 1 ]
  run lib 'bass_proton_crashed 130 0 0'
  [ "$status" -eq 1 ]
  run lib 'bass_proton_crashed 1 0 1' # stopping
  [ "$status" -eq 1 ]
  run lib 'bass_proton_crashed 1 30 0' # BASS_PF_WINDOW=2 here
  [ "$status" -eq 1 ]
  BASS_PF_WINDOW=30 run lib 'bass_proton_crashed 1 29 0 && ! bass_proton_crashed 1 30 0'
  [ "$status" -eq 0 ]
}

@test "bass_proton_swap rewrites the argv element and STEAM_COMPAT_TOOL_PATHS in place" {
  STEAM_COMPAT_TOOL_PATHS="$GE:$SLR" run lib 'cmd=(mangohud "$1/_v2-entry-point" -- "$2/proton" waitforexitandrun "a b")
    bass_proton_swap "$3" || exit 1
    printf "%s|" "${cmd[@]}"; echo; printf "%s\n" "$STEAM_COMPAT_TOOL_PATHS"; bash -c "echo \$STEAM_COMPAT_TOOL_PATHS"' _ "$SLR" "$GE" "$EXP"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "mangohud|$SLR/_v2-entry-point|--|$EXP/proton|waitforexitandrun|a b|" ]
  [ "${lines[1]}" = "$EXP:$SLR" ]
  [ "${lines[2]}" = "$EXP:$SLR" ]
  # no Proton in argv (a native game): nothing changes
  STEAM_COMPAT_TOOL_PATHS="$SLR" run lib 'cmd=("$1/_v2-entry-point" -- game); bass_proton_swap "$2"; r=$?; printf "%s|" "$r" "${cmd[@]}" "$STEAM_COMPAT_TOOL_PATHS"' _ "$SLR" "$EXP"
  [ "$output" = "1|$SLR/_v2-entry-point|--|game|$SLR|" ]
}

# --- PROTON_RUN at launch ---

@test "PROTON_RUN swaps Proton for this launch without touching Steam's files" {
  "$BASS" game set 1422450 "proton_run=Proton - Experimental"
  local before
  before="$(sha256sum "$STEAM/config/config.vdf")"
  play "$GE" -x
  [ "$status" -eq 0 ]
  assert_called "proton Proton - Experimental waitforexitandrun $BASS_ROOT/game/Game.exe -x TOOLS=$EXP:$SLR"
  ! grep -q '^proton GE-Proton10-25' "$BASS_TEST_LOG" || false
  [ "$(sha256sum "$STEAM/config/config.vdf")" = "$before" ]
  [ ! -e "$STEAM/steamapps/common/Proton - Experimental/user_settings.py" ]
  [ "$(cat "$AUTO")" = "PROTON_RUN=Proton - Experimental" ]
  [ -z "$(notified)" ]
}

@test "a saved PROTON_RUN older than Steam's tool is not used, is cleared, and the owner is told" {
  "$BASS" game set 1422450 proton_run=GE-Proton9-20
  play "$GE" -x
  [ "$status" -eq 0 ]
  assert_called "proton GE-Proton10-25 waitforexitandrun $BASS_ROOT/game/Game.exe -x TOOLS=$GE:$SLR"
  ! grep -q '^proton GE-Proton9-20' "$BASS_TEST_LOG" || false
  [[ "$output" == *"bass-game: "*"GE-Proton9-20"*"older"*"; starting without it"* ]]
  [ ! -e "$AUTO" ]
  [ "$(notified)" = "notify-send --app-name=Bass --icon=bass-game Bass Steam now has a newer Proton for Deadlock, so Bass went back to Steam's choice." ]
  # WINCLASS in the same file is kept
  "$BASS" game set 1422450 proton_run=GE-Proton9-20 winclass=deadlock
  play "$GE"
  [ "$(cat "$AUTO")" = "WINCLASS=deadlock" ]
}

@test "a saved PROTON_RUN as new as Steam's tool (or newer) is still used" {
  make_tool "$EXP" 1765000000 experimental-same 1628350 # same timestamp as GE
  "$BASS" game set 1422450 "proton_run=Proton - Experimental"
  play "$GE"
  [ "$status" -eq 0 ]
  assert_called "proton Proton - Experimental waitforexitandrun $BASS_ROOT/game/Game.exe TOOLS=$EXP:$SLR"
  [ "$(cat "$AUTO")" = "PROTON_RUN=Proton - Experimental" ]
  # newer (GE-Proton10-26 over GE-Proton10-25)
  : >"$BASS_TEST_LOG"
  "$BASS" game set 1422450 proton_run=proton-ge-custom
  play "$GE"
  assert_called "proton proton-ge-custom waitforexitandrun $BASS_ROOT/game/Game.exe TOOLS=$GESYS:$SLR"
  [ "$(cat "$AUTO")" = "PROTON_RUN=proton-ge-custom" ]
  [ -z "$(notified)" ]
}

@test "an unknown PROTON_RUN tool starts the game unchanged with a note" {
  "$BASS" game set 1422450 proton_run=GE-Proton8-1
  play "$GE"
  [ "$status" -eq 0 ]
  assert_called "proton GE-Proton10-25 waitforexitandrun $BASS_ROOT/game/Game.exe TOOLS=$GE:$SLR"
  [[ "$output" == *"bass-game: "*"GE-Proton8-1"*"; starting without it"* ]]
  # a PROTON_RUN tool on another runtime is not used either
  make_tool "$EXP" 1765500000 experimental 1391110
  "$BASS" game set 1422450 "proton_run=Proton - Experimental"
  : >"$BASS_TEST_LOG"
  play "$GE"
  [ "$status" -eq 0 ]
  assert_called "proton GE-Proton10-25 waitforexitandrun $BASS_ROOT/game/Game.exe TOOLS=$GE:$SLR"
  [[ "$output" == *"; starting without it"* ]]
}

@test "without game-proton.sh a saved PROTON_RUN gives a plain note and Steam's Proton" {
  "$BASS" game set 1422450 "proton_run=Proton - Experimental"
  local lib="$BASS_ROOT/testlib" f
  mkdir -p "$lib"
  for f in "$BASS_REPO_DIR"/packages/bass-cli/lib/*.sh; do ln -s "$f" "$lib/"; done
  rm -f "$lib/game-proton.sh"
  BASS_LIB="$lib" play "$GE"
  [ "$status" -eq 0 ]
  assert_called "proton GE-Proton10-25 waitforexitandrun $BASS_ROOT/game/Game.exe TOOLS=$GE:$SLR"
  [[ "$output" == *"bass-game: Proton fallback isn't available (game-proton.sh missing); starting without the Proton chosen for this game"* ]]
}

# --- the crash retry ---

@test "GE crash within 30 s: retried once with Proton - Experimental, Boost still on; after 30 s running PROTON_RUN is saved and the notification text matches the spec" {
  tool_rc "$GE" 0 1
  tool_rc "$EXP" 3 0
  play "$GE" -x
  [ "$status" -eq 0 ]
  [ "$(calls)" = "bass boost on --game --sched|proton GE-Proton10-25|proton Proton - Experimental|bass boost off|" ]
  assert_called "proton Proton - Experimental waitforexitandrun $BASS_ROOT/game/Game.exe -x TOOLS=$EXP:$SLR"
  # saved while the retry still ran, in Bass's own file (not the profile)
  assert_called "during: PROTON_RUN=Proton - Experimental"
  [ "$(cat "$AUTO")" = "PROTON_RUN=Proton - Experimental" ]
  [ ! -e "$BASS_ROOT/home/tester/.config/bass/games/1422450.conf" ]
  [ "$(notified)" = "notify-send --app-name=Bass --icon=bass-game Bass Deadlock crashed on start with Proton-GE. Bass started it again with Proton Experimental, and it worked: Bass will use Proton Experimental for Deadlock from now on. (Control Center > Games to change.)" ]
  # the next launch uses it by the same swap
  : >"$BASS_TEST_LOG"
  tool_rc "$EXP" 0 0
  play "$GE"
  [ "$(calls)" = "bass boost on --game --sched|proton Proton - Experimental|bass boost off|" ]
}

@test "both fail: second notification, nothing saved" {
  tool_rc "$GE" 0 1
  tool_rc "$EXP" 0 3
  play "$GE"
  [ "$status" -eq 3 ]
  [ "$(calls)" = "bass boost on --game --sched|proton GE-Proton10-25|proton Proton - Experimental|bass boost off|" ]
  [ ! -e "$AUTO" ]
  [ "$(notified)" = "notify-send --app-name=Bass --icon=bass-game Bass Deadlock crashed on start with Proton-GE and with Proton Experimental. Bass changed nothing." ]
}

@test "Valve Proton crash -> newest GE" {
  tool_rc "$P9" 0 1
  tool_rc "$GESYS" 3 0
  play "$P9"
  [ "$status" -eq 0 ]
  [ "$(calls)" = "bass boost on --game --sched|proton Proton 9.0 (Beta)|proton proton-ge-custom|bass boost off|" ]
  assert_called "proton proton-ge-custom waitforexitandrun $BASS_ROOT/game/Game.exe TOOLS=$GESYS:$SLR"
  [ "$(cat "$AUTO")" = "PROTON_RUN=proton-ge-custom" ]
  [ "$(notified)" = "notify-send --app-name=Bass --icon=bass-game Bass Deadlock crashed on start with Proton 9.0 (Beta). Bass started it again with Proton-GE, and it worked: Bass will use Proton-GE for Deadlock from now on. (Control Center > Games to change.)" ]
}

@test "the retry runs in its own scope with suffix -retry" {
  tool_rc "$GE" 0 1
  tool_rc "$EXP" 0 0
  play "$GE"
  [ "$status" -eq 0 ]
  grep -Eq '^systemd-run --user --scope --quiet --slice=bass-game.slice --unit=bass-game-1422450-[0-9]+ -- bash -c .*/GE-Proton10-25/proton ' "$BASS_TEST_LOG"
  grep -Eq '^systemd-run --user --scope --quiet --slice=bass-game.slice --unit=bass-game-1422450-[0-9]+-retry -- bash -c .*/Proton - Experimental/proton ' "$BASS_TEST_LOG"
  # a retry that exits 0 before 30 s: not known to work, so not saved; told
  [ ! -e "$AUTO" ]
  [[ "$(notified)" == "notify-send --app-name=Bass --icon=bass-game Bass Deadlock crashed on start with Proton-GE. Bass started it again with Proton Experimental"*"Bass changed nothing." ]]
}

@test "never retried: a native game" {
  echo '#!/usr/bin/env bash
echo native >>"$BASS_TEST_LOG"; exit 1' >"$BASS_ROOT/game/native"
  chmod +x "$BASS_ROOT/game/native"
  SteamAppId=1422450 STEAM_COMPAT_TOOL_PATHS="$SLR" run "$GAME" "$SLR/_v2-entry-point" --verb=waitforexitandrun -- "$BASS_ROOT/game/native"
  [ "$status" -eq 1 ]
  [ "$(grep -c '^native' "$BASS_TEST_LOG")" -eq 1 ]
  ! grep -q '^proton' "$BASS_TEST_LOG" || false
  [ -z "$(notified)" ]
}

@test "never retried: exit 0, and exits by a signal (143, 137, 130)" {
  local rc
  for rc in 0 143 137 130; do
    : >"$BASS_TEST_LOG"
    tool_rc "$GE" 0 "$rc"
    play "$GE"
    [ "$status" -eq "$rc" ]
    [ "$(calls)" = "bass boost on --game --sched|proton GE-Proton10-25|bass boost off|" ]
    ! grep -q '^notify-send' "$BASS_TEST_LOG" || false
  done
  [ ! -e "$AUTO" ]
}

@test "never retried: TERM to bass-game (Steam's Stop button), even if the game then exits 1" {
  tool_rc "$GE" 20 0
  SteamAppId=1422450 STEAM_COMPAT_TOOL_PATHS="$GE:$SLR" TERM_RC=1 "$GAME" \
    "$SLR/_v2-entry-point" --verb=waitforexitandrun -- "$GE/proton" waitforexitandrun "$BASS_ROOT/game/Game.exe" &
  local pid=$!
  for _ in $(seq 50); do [ -e "$FX/started-GE-Proton10-25" ] && break; sleep 0.1; done
  [ -e "$FX/started-GE-Proton10-25" ]
  kill -TERM "$pid"
  local rc=0
  wait "$pid" || rc=$?
  [ "$rc" -eq 1 ]
  grep -q '^proton GE-Proton10-25 stopped' "$BASS_TEST_LOG"
  [ "$(calls)" = "bass boost on --game --sched|proton GE-Proton10-25|bass boost off|" ]
  [ ! -e "$AUTO" ]
  sleep 0.5
  ! grep -q '^notify-send' "$BASS_TEST_LOG" || false
}

@test "never retried: a crash after the window" {
  tool_rc "$GE" 3 1
  play "$GE"
  [ "$status" -eq 1 ]
  [ "$(calls)" = "bass boost on --game --sched|proton GE-Proton10-25|bass boost off|" ]
  [ -z "$(notified)" ]
}

@test "never retried: PROTON_FALLBACK=off" {
  mkdir -p "$BASS_ROOT/home/tester/.config/bass"
  echo PROTON_FALLBACK=off >"$BASS_ROOT/home/tester/.config/bass/bass.conf"
  tool_rc "$GE" 0 1
  play "$GE"
  [ "$status" -eq 1 ]
  [ "$(calls)" = "bass boost on --game --sched|proton GE-Proton10-25|bass boost off|" ]
  [ -z "$(notified)" ]
}

@test "never retried: PROTON_RUN already set" {
  "$BASS" game set 1422450 "proton_run=Proton - Experimental"
  tool_rc "$EXP" 0 1
  play "$GE"
  [ "$status" -eq 1 ]
  [ "$(calls)" = "bass boost on --game --sched|proton Proton - Experimental|bass boost off|" ]
  [ "$(cat "$AUTO")" = "PROTON_RUN=Proton - Experimental" ]
  [ -z "$(notified)" ]
}

@test "the retry stopped by the owner within 30 s: nothing saved, still told" {
  tool_rc "$GE" 0 1
  tool_rc "$EXP" 20 0
  SteamAppId=1422450 STEAM_COMPAT_TOOL_PATHS="$GE:$SLR" "$GAME" \
    "$SLR/_v2-entry-point" --verb=waitforexitandrun -- "$GE/proton" waitforexitandrun "$BASS_ROOT/game/Game.exe" &
  local pid=$!
  for _ in $(seq 50); do [ -e "$FX/started-Proton - Experimental" ] && break; sleep 0.1; done
  [ -e "$FX/started-Proton - Experimental" ]
  kill -TERM "$pid"
  local rc=0
  wait "$pid" || rc=$?
  [ "$rc" -eq 143 ]
  [ "$(calls)" = "bass boost on --game --sched|proton GE-Proton10-25|proton Proton - Experimental|bass boost off|" ]
  [ ! -e "$AUTO" ]
  [[ "$(notified)" == *"Bass started it again with Proton Experimental"*"Bass changed nothing." ]]
}

# --- Stop (TERM) before the game, or before the retry, is running ---

@test "TERM during the scope probe: the game never starts, the teardown runs, exit 143" {
  mkdir -p "$BASS_ROOT/slow"
  cat >"$BASS_ROOT/slow/systemd-run" <<SH
#!/usr/bin/env bash
case "\$*" in
  *"-- true") echo probing >>"$BASS_TEST_LOG"; sleep 2 ;;
esac
exec "$BASS_REPO_DIR/tests/stubs/systemd-run" "\$@"
SH
  chmod +x "$BASS_ROOT/slow/systemd-run"
  PATH="$BASS_ROOT/slow:$PATH" SteamAppId=1422450 STEAM_COMPAT_TOOL_PATHS="$GE:$SLR" "$GAME" \
    "$SLR/_v2-entry-point" --verb=waitforexitandrun -- "$GE/proton" waitforexitandrun "$BASS_ROOT/game/Game.exe" 3>&- >/dev/null 2>&1 &
  local pid=$!
  for _ in $(seq 50); do grep -q '^probing' "$BASS_TEST_LOG" && break; sleep 0.1; done
  grep -q '^probing' "$BASS_TEST_LOG"
  kill -TERM "$pid"
  local rc=0
  wait "$pid" || rc=$?
  [ "$rc" -eq 143 ]
  [ "$(calls)" = "bass boost on --game --sched|bass boost off|" ]
  ! grep -q '^systemd-run .*--unit=bass-game-1422450-' "$BASS_TEST_LOG" || false
  [ -z "$(ls -A "$BASS_ROOT/run/user/1000/bass/game-run" 2>/dev/null)" ]
}

@test "TERM just before the Proton retry: the retry never starts, and nothing says it did" {
  local lib="$BASS_ROOT/testlib" f
  mkdir -p "$lib"
  for f in "$BASS_REPO_DIR"/packages/bass-cli/lib/*.sh; do ln -s "$f" "$lib/"; done
  rm -f "$lib/game-proton.sh"
  # Stop arrives while bass-game is naming the fallback tool, after its own
  # check and before the retry is launched
  cat >"$lib/game-proton.sh" <<SH
. "$BASS_REPO_DIR/packages/bass-cli/lib/game-proton.sh"
eval "\$(declare -f bass_proton_label | sed '1s/bass_proton_label/_real_label/')"
bass_proton_label() {
  case "\$1" in *Experimental) kill -TERM "\$\$" ;; esac
  _real_label "\$1"
}
SH
  tool_rc "$GE" 0 1
  BASS_LIB="$lib" play "$GE"
  [ "$status" -eq 143 ]
  [ "$(calls)" = "bass boost on --game --sched|proton GE-Proton10-25|bass boost off|" ]
  [ ! -e "$AUTO" ]
  [ -z "$(notified)" ]
  [ -z "$(ls -A "$BASS_ROOT/run/user/1000/bass/game-run" 2>/dev/null)" ]
}
