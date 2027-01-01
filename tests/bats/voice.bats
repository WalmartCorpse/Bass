load helpers

# bass voice: Talk to Bass. Tap the shortcut (Meta+Z), speak, Bass stops
# listening when you go quiet (or at 5 s). "Bass, goodnight" = sleep,
# "Bass, kill frequency" = shut down after a 10 s countdown, "Bass, cancel"
# stops that countdown. Vesktop's mic is muted while Bass listens.

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export XDG_RUNTIME_DIR=/run/user/1000
  export HOME=/home/tester
  unset XDG_DATA_HOME XDG_CONFIG_HOME
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  FB="$BASS_ROOT/fakebin"
  mkdir -p "$FB"
  export PATH="$FB:$PATH"
  RT="$BASS_ROOT/run/user/1000/bass"
  OVR="$BASS_ROOT/home/tester/.local/share/kglobalaccel/org.bass.voice.desktop"
  PAREC_PID="$(dirname "$BASS_TEST_LOG")/parec.pid"
  RECOG_PID="$(dirname "$BASS_TEST_LOG")/recognise.pid"

  # pactl: Vesktop's capture streams come from $FX/source-outputs.json,
  # sources from $FX/sources; every call is logged like the other stubs.
  cat >"$FB/pactl" <<'X'
#!/usr/bin/env bash
printf '%s\n' "pactl $*" >>"$BASS_TEST_LOG"
case "$*" in
  "-f json list source-outputs")
    [ -f "$BASS_STUB_FIXTURES/pactl.list.rc" ] && exit "$(cat "$BASS_STUB_FIXTURES/pactl.list.rc")"
    cat "$BASS_STUB_FIXTURES/source-outputs.json" 2>/dev/null || echo '[]' ;;
  "list short sources") cat "$BASS_STUB_FIXTURES/sources" 2>/dev/null ;;
  set-source-output-mute*" 0")
    [ -f "$BASS_STUB_FIXTURES/pactl.unmute.rc" ] && exit "$(cat "$BASS_STUB_FIXTURES/pactl.unmute.rc")" ;;
  set-source-output-mute*)
    [ -f "$BASS_STUB_FIXTURES/pactl.mute.rc" ] && exit "$(cat "$BASS_STUB_FIXTURES/pactl.mute.rc")" ;;
esac
exit 0
X
  # the recogniser: prints $FX/heard (goodnight|shutdown|cancel|none) and
  # exits with $FX/recognise.rc; $FX/recognise.hold keeps it "listening".
  cat >"$FB/recognise" <<'X'
#!/usr/bin/env bash
printf '%s\n' "recognise $*" >>"$BASS_TEST_LOG"
echo $$ >"$(dirname "$BASS_TEST_LOG")/recognise.pid"
[ -f "$BASS_STUB_FIXTURES/recognise.hold" ] && exec sleep 30
[ -f "$BASS_STUB_FIXTURES/heard" ] && cat "$BASS_STUB_FIXTURES/heard"
exit "$(cat "$BASS_STUB_FIXTURES/recognise.rc" 2>/dev/null || echo 0)"
X
  # the countdown window: logs, then waits for the cancel file for
  # $FX/countdown.secs (default 0) and exits 1 if it came, else 0 (time up);
  # $FX/countdown.rc forces an exit code (a key, a click, a broken window).
  cat >"$FB/countdown" <<'X'
#!/usr/bin/env bash
printf '%s\n' "countdown $*" >>"$BASS_TEST_LOG"
[ -f "$BASS_STUB_FIXTURES/countdown.rc" ] && exit "$(cat "$BASS_STUB_FIXTURES/countdown.rc")"
cancel=""
while [ $# -gt 0 ]; do [ "$1" = --cancel-file ] && cancel="$2"; shift; done
end=$(( $(date +%s%N) + $(cat "$BASS_STUB_FIXTURES/countdown.secs" 2>/dev/null || echo 0) * 1000000000 ))
while [ "$(date +%s%N)" -lt "$end" ]; do
  [ -e "$cancel" ] && exit 1
  sleep 0.05
done
[ -e "$cancel" ] && exit 1
exit 0
X
  chmod +x "$FB/pactl" "$FB/recognise" "$FB/countdown"
  export BASS_VOICE_RECOGNISE="$FB/recognise"
  export BASS_VOICE_COUNTDOWN="$FB/countdown"
  export BASS_VOICE_STEAM_WAIT=2
  export BASS_VOICE_DING_WAIT=0
  install_voice_bits
}

teardown() {
  [ -f "$PAREC_PID" ] && kill "$(cat "$PAREC_PID")" 2>/dev/null
  [ -f "$RECOG_PID" ] && kill "$(cat "$RECOG_PID")" 2>/dev/null
  [ -n "${BG:-}" ] && kill "$BG" 2>/dev/null
  rm -rf "$FX"
  teardown_bass_env
}

OSD="qdbus6 org.kde.plasmashell /org/kde/osdService org.kde.osdService.showText"
SHUTDOWN="qdbus6 org.kde.Shutdown /Shutdown org.kde.Shutdown.logoutAndShutdown"
GOXLR_MIC=alsa_input.usb-TC-Helicon_GoXLRMini-00.HiFi__Headset__source

install_voice_bits() {
  install -Dm644 "$BASS_REPO_DIR/packages/bass-branding/sounds/Bass/stereo/bass-voice-ok.oga" \
    "$BASS_ROOT/usr/share/sounds/Bass/stereo/bass-voice-ok.oga"
  install -Dm644 "$BASS_REPO_DIR/packages/bass-cli/kglobalaccel/org.bass.voice.desktop" \
    "$BASS_ROOT/usr/share/kglobalaccel/org.bass.voice.desktop"
}

# Vesktop (two streams, one already muted by the owner) and a browser.
vesktop_streams() {
  cat >"$FX/source-outputs.json" <<'J'
[
 {"index": 75, "mute": false, "properties": {"application.name": "Vesktop", "application.process.binary": "vesktop", "media.name": "RecordStream"}},
 {"index": 76, "mute": false, "properties": {"application.name": "Chromium input", "application.process.binary": "VESKTOP"}},
 {"index": 77, "mute": true,  "properties": {"application.name": "vesktop", "application.process.binary": "vesktop"}},
 {"index": 80, "mute": false, "properties": {"application.name": "Zen", "application.process.binary": "zen"}},
 {"index": 81, "mute": false, "properties": {"application.name": "OBS", "application.process.binary": "obs"}}
]
J
}

wait_called() {
  local i
  for i in $(seq 1 60); do
    grep -qxF -- "$1" "$BASS_TEST_LOG" && return 0
    sleep 0.05
  done
  assert_called "$1"
}

not_called() {
  if grep -qF -- "$1" "$BASS_TEST_LOG"; then
    echo "unexpected call: $1" >&2
    sed 's/^/  /' "$BASS_TEST_LOG" >&2
    return 1
  fi
}

# not_running <pidfile>: the process in pidfile has gone (a bare `! cmd` would
# not fail a bats test)
not_running() {
  if kill -0 "$(cat "$1")" 2>/dev/null; then
    echo "still running: $1" >&2
    return 1
  fi
}

# line number of the first log line that starts with $1
line_of() { grep -nF -- "$1" "$BASS_TEST_LOG" | head -n1 | cut -d: -f1; }

ding_played() { wait_called "pw-play $BASS_ROOT/usr/share/sounds/Bass/stereo/bass-voice-ok.oga"; }
no_ding() {
  sleep 0.2
  not_called "bass-voice-ok"
}

# ---- the recogniser's mapping (no Vosk) ------------------------------------------

@test "recogniser maps transcripts to commands (no Vosk needed)" {
  local r="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-voice-recognise"
  [ -x "$r" ]
  run "$r" --map "bass goodnight"
  [ "$status" -eq 0 ] && [ "$output" = goodnight ]
  run "$r" --map "bass good night"
  [ "$status" -eq 0 ] && [ "$output" = goodnight ]
  run "$r" --map "bass kill frequency"
  [ "$output" = shutdown ]
  run "$r" --map "bass cancel"
  [ "$output" = cancel ]
  run "$r" --map "  Bass   Kill Frequency "
  [ "$output" = shutdown ]
  local noise
  for noise in "" "[unk]" "bass" "good night" "bass good" "kill frequency" "bass [unk]" "bass kill frequency [unk]" \
    "bass goodnight bass kill frequency" "the bass is loud"; do
    run "$r" --map "$noise"
    [ "$status" -eq 0 ]
    [ "$output" = none ] || { echo "'$noise' -> $output" >&2; return 1; }
  done
}

@test "the recogniser's grammar is the brief's plus \"bass good night\"" {
  run python3 -I -c 'import importlib.machinery as m, importlib.util as u, json, sys
spec = u.spec_from_loader("r", m.SourceFileLoader("r", sys.argv[1]))
mod = u.module_from_spec(spec); spec.loader.exec_module(mod)
print(json.dumps(mod.GRAMMAR)); assert "vosk" not in sys.modules' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-voice-recognise"
  [ "$status" -eq 0 ]
  [ "$output" = '["bass goodnight", "bass good night", "bass kill frequency", "bass cancel", "[unk]"]' ]
}

# ---- listen: mute Vesktop, record, recognise, act --------------------------------

@test "listen: OSD, mutes Vesktop's capture streams, records 16 kHz mono from the GoXLR Chat Mic, unmutes" {
  vesktop_streams
  printf '52\t%s\tPipeWire\ts16le 1ch 48000Hz\tRUNNING\n' "$GOXLR_MIC" >"$FX/sources"
  echo none >"$FX/heard"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  assert_called "$OSD bass-voice Listening…"
  assert_called "pactl set-source-output-mute 75 1"
  assert_called "pactl set-source-output-mute 76 1"
  # not someone else's stream, and not one the owner muted himself
  not_called "set-source-output-mute 77"
  not_called "set-source-output-mute 80"
  not_called "set-source-output-mute 81"
  assert_called "parec --device=$GOXLR_MIC --rate=16000 --channels=1 --format=s16le --raw --latency-msec=100 --client-name=Bass --stream-name=Bass voice"
  # muted before Bass opened the mic, unmuted after
  [ "$(line_of "pactl set-source-output-mute 75 1")" -lt "$(line_of "parec ")" ]
  assert_called "pactl set-source-output-mute 75 0"
  assert_called "pactl set-source-output-mute 76 0"
  [ "$(line_of "pactl set-source-output-mute 75 0")" -gt "$(line_of "recognise")" ]
  [ ! -e "$RT/voice.muted" ]
  # parec is not left running
  not_running "$PAREC_PID"
}

@test "end to end with the real recogniser (fake Vosk): parec audio -> Bass, goodnight -> suspend" {
  command -v python3 >/dev/null || skip "python3 not installed"
  unset BASS_VOICE_RECOGNISE
  export BASS_VOICE_RECOGNISE="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-voice-recognise"
  # a model on disk and a stand-in vosk module that reports what it was fed
  local model="$BASS_ROOT/model"
  mkdir -p "$model/am" "$model/conf" "$BASS_ROOT/py/vosk"
  : >"$model/am/final.mdl"
  : >"$model/conf/model.conf"
  export BASS_VOICE_MODEL="$model"
  cat >"$BASS_ROOT/py/vosk/__init__.py" <<'P'
import json, os
def SetLogLevel(level): pass
class Model:
    def __init__(self, model_path=None, model_name=None, lang=None):
        assert model_path == os.environ["BASS_VOICE_MODEL"] and not model_name and not lang
class KaldiRecognizer:
    def __init__(self, model, rate, grammar):
        self.n = 0
        open(os.environ["FAKE_VOSK_LOG"], "a").write(f"rate={rate} grammar={grammar}\n")
    def AcceptWaveform(self, data):
        self.n += len(data)
    def FinalResult(self):
        open(os.environ["FAKE_VOSK_LOG"], "a").write(f"bytes={self.n}\n")
        return json.dumps({"text": "bass goodnight"})
P
  export PYTHONPATH="$BASS_ROOT/py" FAKE_VOSK_LOG="$BASS_ROOT/vosk.log"
  # 0.5 s of speech-loud noise, then 1.5 s of silence (16 kHz mono s16le)
  python3 -c 'import random, sys; r = random.Random(1)
sys.stdout.buffer.write(b"".join(r.randint(-8000, 8000).to_bytes(2, "little", signed=True) for _ in range(8000)) + bytes(48000))' \
    >"$FX/parec"
  vesktop_streams
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  grep -qx 'rate=16000 grammar=\["bass goodnight", "bass good night", "bass kill frequency", "bass cancel", "\[unk\]"\]' "$BASS_ROOT/vosk.log"
  # 0.5 s of speech + 0.8 s of silence, then it stopped listening
  local n
  n="$(sed -n 's/^bytes=//p' "$BASS_ROOT/vosk.log")"
  ((n >= 2 * 16000 * 13 / 10 - 1600 && n <= 2 * 16000 * 13 / 10 + 1600))
  ding_played
  assert_called "systemctl suspend"
  assert_called "pactl set-source-output-mute 75 0"
  not_running "$PAREC_PID"
}

@test "listen without the GoXLR records from the default source" {
  echo none >"$FX/heard"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  grep -qF "parec --device=@DEFAULT_SOURCE@ --rate=16000" "$BASS_TEST_LOG"
}

@test "listen: nothing understood -> OSD \"Didn't catch that\", no ding, nothing done" {
  echo none >"$FX/heard"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  assert_called "$OSD bass-voice Didn't catch that"
  no_ding
  not_called "systemctl"
  not_called "countdown"
}

@test "Bass, goodnight -> the ding, then systemctl suspend" {
  vesktop_streams
  echo goodnight >"$FX/heard"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  ding_played
  assert_called "systemctl suspend"
  # Vesktop is unmuted before the PC sleeps
  [ "$(line_of "pactl set-source-output-mute 75 0")" -lt "$(line_of "systemctl suspend")" ]
  not_called "Didn't catch that"
}

@test "Bass, kill frequency -> the ding, countdown, steam -shutdown, then Plasma's shutdown, in that order" {
  echo shutdown >"$FX/heard"
  echo steam >"$FX/pgrep.running"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  ding_played
  assert_called "countdown --seconds 10 --cancel-file $RT/voice.cancel --key Meta+Z"
  assert_called "steam -shutdown"
  assert_called "$SHUTDOWN"
  local c s p
  c="$(line_of "countdown ")"
  s="$(line_of "steam -shutdown")"
  p="$(line_of "$SHUTDOWN")"
  [ "$c" -lt "$s" ] && [ "$s" -lt "$p" ]
}

@test "bass voice shutdown waits for Steam to exit before Plasma's shutdown" {
  echo steam >"$FX/pgrep.running"
  : >"$FX/steam.lingers"   # Steam takes a moment to close
  run "$BASS" voice shutdown
  [ "$status" -eq 0 ]
  local s p
  s="$(grep -nxF "steam -shutdown" "$BASS_TEST_LOG" | cut -d: -f1)"
  p="$(line_of "$SHUTDOWN")"
  # pgrep was asked again after -shutdown, until Steam was gone
  [ "$(grep -n 'pgrep .*-x steam' "$BASS_TEST_LOG" | tail -n1 | cut -d: -f1)" -gt "$s" ]
  [ "$p" -gt "$s" ]
}

@test "bass voice shutdown without Steam running never starts Steam" {
  run "$BASS" voice shutdown
  [ "$status" -eq 0 ]
  not_called "steam -shutdown"
  assert_called "$SHUTDOWN"
}

@test "Steam that never exits: Plasma's shutdown still comes after the wait (Plasma closes it)" {
  echo steam >"$FX/pgrep.running"
  : >"$FX/steam.stays"
  local t0=$SECONDS
  run "$BASS" voice shutdown
  [ "$status" -eq 0 ]
  ((SECONDS - t0 >= 2))
  assert_called "$SHUTDOWN"
}

@test "Plasma's shutdown unreachable -> systemctl poweroff" {
  echo "1 org.kde.Shutdown*" >"$FX/qdbus6.rc"
  run "$BASS" voice shutdown
  assert_called "$SHUTDOWN"
  assert_called "systemctl poweroff"
}

@test "kill frequency while grandMA3 runs: no countdown, OSD + notification, nothing shuts down" {
  echo grandMA3.exe >"$FX/pgrep.running"
  echo steam >>"$FX/pgrep.running"
  echo shutdown >"$FX/heard"
  run "$BASS" voice listen
  ding_played
  assert_called "$OSD bass-voice Save your show and close grandMA3 first"
  assert_called "notify-send --app-name=Bass --icon=bass-voice grandMA3 is open Save your show and close grandMA3 first"
  not_called "countdown"
  not_called "steam -shutdown"
  not_called "org.kde.Shutdown"
  not_called "poweroff"
}

@test "grandMA3 detection uses the installed MA3 program's name from the MA3 prefix" {
  mkdir -p "$BASS_ROOT/home/tester/.local/share/bass"
  printf 'version=2.4.2.2\nexe=Program Files/MA Lighting Technologies/grandMA3/gma3_2.4.2/bin/app_gma3/grandMA3onPC.exe\n' \
    >"$BASS_ROOT/home/tester/.local/share/bass/ma3.state"
  echo grandMA3onPC.ex >"$FX/pgrep.running" # /proc comm: 15 characters
  run "$BASS" voice shutdown
  [ "$status" -eq 1 ]
  not_called "countdown"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/ma3.sh"; bass_ma3_running'
  [ "$status" -eq 0 ]
  # also by its command line (the Windows path Wine gives the process), any case
  printf '%s\n' '(^|/|\\)grandMA3onPC[.]exe( |$)' >"$FX/pgrep.running"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/ma3.sh"; bass_ma3_running'
  [ "$status" -eq 0 ]
  assert_called "pgrep -u $(id -u) -i -f "'(^|/|\\)grandMA3onPC[.]exe( |$)'
  : >"$FX/pgrep.running"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/ma3.sh"; bass_ma3_running'
  [ "$status" -eq 1 ]
}

@test "grandMA3 running = bass ma3 launch's lock is held, whatever the processes are called" {
  mkdir -p "$RT"
  bash -c 'exec 9>"$1"; flock -s 9; exec sleep 3' _ "$RT/ma3.lock" &
  BG=$!
  for _ in $(seq 40); do flock -n "$RT/ma3.lock" true || break; sleep 0.05; done
  run "$BASS" voice shutdown
  [ "$status" -eq 1 ]
  assert_called "$OSD bass-voice Save your show and close grandMA3 first"
  not_called "countdown"
  kill "$BG"
  wait "$BG" 2>/dev/null || true
  BG=""
  # the lock file alone (MA3 closed) is not "running"
  : >"$BASS_TEST_LOG"
  run "$BASS" voice shutdown
  [ "$status" -eq 0 ]
  assert_called "$SHUTDOWN"
}

@test "grandMA3 running = a process with WINEPREFIX=<the MA3 prefix>, whatever its name" {
  local prefix="$BASS_ROOT/home/tester/.local/share/bass/ma3"
  mkdir -p "$BASS_ROOT/proc/4242" "$BASS_ROOT/proc/4243" "$BASS_ROOT/proc/self"
  printf 'HOME=/home/tester\0WINEPREFIX=%s/other\0' "$prefix" >"$BASS_ROOT/proc/4243/environ"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/ma3.sh"; bass_ma3_running'
  [ "$status" -eq 1 ]
  printf 'HOME=/home/tester\0WINEPREFIX=%s\0WINEARCH=win64\0' "$prefix" >"$BASS_ROOT/proc/4242/environ"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/ma3.sh"; bass_ma3_running'
  [ "$status" -eq 0 ]
  run "$BASS" voice shutdown
  [ "$status" -eq 1 ]
  not_called "countdown"
  printf 'WINEPREFIX=%s/\0' "$prefix" >"$BASS_ROOT/proc/4242/environ"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/ma3.sh"; bass_ma3_running'
  [ "$status" -eq 0 ]
}

@test "grandMA3 by WINEPREFIX is found even when other environ files cannot be read" {
  # root's 0400 environ files and pids that vanish mid-scan make grep report an
  # error (exit 2) even when another file matched
  local prefix="$BASS_ROOT/home/tester/.local/share/bass/ma3"
  mkdir -p "$BASS_ROOT/proc/4242" "$BASS_ROOT/proc/4244/environ" "$BASS_ROOT/proc/1"
  printf 'WINEPREFIX=%s\0' "$prefix" >"$BASS_ROOT/proc/4242/environ"
  ln -s /nonexistent "$BASS_ROOT/proc/1/environ"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/ma3.sh"; bass_ma3_running'
  [ "$status" -eq 0 ]
  # and with no match, the errors do not count as running
  rm -rf "$BASS_ROOT/proc/4242"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/ma3.sh"; bass_ma3_running'
  [ "$status" -eq 1 ]
}

@test "grandMA3 opened during the countdown: still nothing shuts down" {
  cat >"$FB/countdown" <<'X'
#!/usr/bin/env bash
printf '%s\n' "countdown $*" >>"$BASS_TEST_LOG"
echo grandMA3.exe >"$BASS_STUB_FIXTURES/pgrep.running"
exit 0
X
  run "$BASS" voice shutdown
  [ "$status" -eq 1 ]
  assert_called "$OSD bass-voice Save your show and close grandMA3 first"
  not_called "org.kde.Shutdown"
}

@test "countdown cancelled (a key, a click, Cancel) -> nothing shuts down" {
  echo steam >"$FX/pgrep.running"
  echo 1 >"$FX/countdown.rc"
  run "$BASS" voice shutdown
  [ "$status" -eq 0 ]
  [[ "$output" == *"cancelled"* ]]
  not_called "steam -shutdown"
  not_called "org.kde.Shutdown"
  not_called "poweroff"
}

@test "a broken countdown window never shuts down" {
  echo 2 >"$FX/countdown.rc"
  run "$BASS" voice shutdown
  [ "$status" -eq 1 ]
  assert_called "$OSD bass-voice Couldn't show the countdown — not shutting down"
  not_called "org.kde.Shutdown"
  not_called "poweroff"
  rm -f "$FX/countdown.rc"
  # no window at all
  export BASS_VOICE_COUNTDOWN="$BASS_ROOT/nonexistent"
  run "$BASS" voice shutdown
  not_called "org.kde.Shutdown"
  not_called "poweroff"
}

@test "Bass, cancel (another tap) during the countdown: nothing shuts down" {
  echo steam >"$FX/pgrep.running"
  echo 5 >"$FX/countdown.secs"
  "$BASS" voice shutdown >"$BASS_ROOT/shutdown.out" 2>&1 &
  BG=$!
  wait_called "countdown --seconds 10 --cancel-file $RT/voice.cancel --key Meta+Z"
  # the second tap: the first listen is no longer holding the voice lock
  echo cancel >"$FX/heard"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  wait "$BG"
  BG=""
  [[ "$(cat "$BASS_ROOT/shutdown.out")" == *cancelled* ]]
  ding_played
  not_called "steam -shutdown"
  not_called "org.kde.Shutdown"
  not_called "poweroff"
  [ ! -e "$RT/voice.cancel" ]
}

@test "Bass, kill frequency, then Bass, cancel: the full voice path through two taps" {
  echo 5 >"$FX/countdown.secs"
  echo shutdown >"$FX/heard"
  "$BASS" voice listen >/dev/null 2>&1 &
  BG=$!
  wait_called "countdown --seconds 10 --cancel-file $RT/voice.cancel --key Meta+Z"
  echo cancel >"$FX/heard"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  wait "$BG"
  BG=""
  [ "$(grep -c '^recognise' "$BASS_TEST_LOG")" -eq 2 ]
  not_called "org.kde.Shutdown"
}

@test "the real countdown runs isolated (python3 -I) with the voice key" {
  unset BASS_VOICE_COUNTDOWN
  cat >"$FB/python3" <<'X'
#!/usr/bin/env bash
printf '%s\n' "python3 $*" >>"$BASS_TEST_LOG"
exit 1
X
  chmod +x "$FB/python3"
  run "$BASS" voice shutdown
  assert_called "python3 -I -m bass_cc.countdown --seconds 10 --cancel-file $RT/voice.cancel --key Meta+Z"
  not_called "org.kde.Shutdown"
}

@test "KWin rule: the countdown (app id org.bass.voice) is kept above fullscreen windows and gets the focus" {
  local f="$BASS_REPO_DIR/packages/bass-settings/kwin/kwinrulesrc"
  grep -qx 'kwin/kwinrulesrc /etc/xdg/kwinrulesrc 644' "$BASS_REPO_DIR/packages/bass-settings/files.manifest"
  grep -qx 'APP_ID = "org.bass.voice"  # the Wayland app id the KWin rule matches' \
    "$BASS_REPO_DIR/packages/bass-controlcenter/pysrc/bass_cc/countdown.py"
  # the other group is the HUD's: it never takes the focus
  [ "$(sed -n '/^\[bass-hud\]/,$p' "$f" | grep -cx 'wmclass=org.bass.hud\|acceptfocus=false\|acceptfocusrule=2')" -eq 3 ]
  # one rule group, its keys as KWin's rulesettings.kcfg names them
  [ "$(grep -c '^\[' "$f")" -eq 2 ]
  grep -qx '\[bass-voice-countdown\]' "$f"
  grep -qx 'wmclass=org.bass.voice' "$f"
  grep -qx 'wmclassmatch=1' "$f"   # exact
  grep -qx 'above=true' "$f"
  grep -qx 'aboverule=2' "$f"      # force
  grep -qx 'layer=critical-notification' "$f"
  grep -qx 'layerrule=2' "$f"
  grep -qx 'fsplevel=0' "$f"       # focus stealing prevention: none
  grep -qx 'fsplevelrule=2' "$f"
  # /etc/xdg/kwinrulesrc is read only since KWin 6.8.0 (cascaded window rules)
  grep -q 'KWin 6.8.0' "$f"
  local deps
  deps="$(cd "$BASS_REPO_DIR/packages/bass-settings" && bash -c 'source PKGBUILD; printf "%s\n" "${depends[@]}"')"
  grep -qx 'kwin>=6.8' <<<"$deps"
  # no [General]: a user's own rule list must not be replaced or replace it
  if grep -q '^\[General\]' "$f"; then return 1; fi
  # every other line is a comment or key=value
  if grep -vE '^(#.*|\[[a-z-]+\]|[A-Za-z]+=.*|)$' "$f"; then return 1; fi
}

@test "a stale cancel from earlier does not cancel the next shutdown" {
  mkdir -p "$RT"
  : >"$RT/voice.cancel"
  run "$BASS" voice shutdown
  assert_called "$SHUTDOWN"
}

@test "a second kill frequency while the countdown is up does not start another" {
  echo 2 >"$FX/countdown.secs"
  "$BASS" voice shutdown >/dev/null 2>&1 &
  BG=$!
  wait_called "countdown --seconds 10 --cancel-file $RT/voice.cancel --key Meta+Z"
  run "$BASS" voice shutdown
  [ "$status" -eq 0 ]
  [ "$(grep -c '^countdown' "$BASS_TEST_LOG")" -eq 1 ]
  wait "$BG"
  BG=""
}

# ---- every exit path unmutes Vesktop -----------------------------------------------

@test "listen killed (TERM) mid-recording: Vesktop unmuted, parec and the recogniser stopped" {
  vesktop_streams
  : >"$FX/recognise.hold"
  export BASS_VOICE_TIMEOUT=20
  "$BASS" voice listen >/dev/null 2>&1 &
  BG=$!
  wait_called "pactl set-source-output-mute 76 1"
  local i
  for i in $(seq 1 60); do [ -s "$PAREC_PID" ] && grep -q '^recognise' "$BASS_TEST_LOG" && break; sleep 0.05; done
  [ -s "$PAREC_PID" ]
  local t0=$SECONDS rc=0
  kill -TERM "$BG"
  wait "$BG" || rc=$?
  BG=""
  ((SECONDS - t0 < 5))
  [ "$rc" -eq 143 ]
  assert_called "pactl set-source-output-mute 75 0"
  assert_called "pactl set-source-output-mute 76 0"
  not_running "$PAREC_PID"
  not_running "$RECOG_PID"
  [ ! -e "$RT/voice.muted" ]
  no_ding
  not_called "systemctl"
}

@test "listen interrupted (INT) mid-recording: Vesktop unmuted" {
  vesktop_streams
  : >"$FX/recognise.hold"
  export BASS_VOICE_TIMEOUT=20 # the time limit must not be what ends it
  # a background job of this (non-interactive) shell would ignore SIGINT:
  # start listen with SIGINT at its default, as kglobalaccel does
  python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execvp(sys.argv[1], sys.argv[1:])' \
    "$BASS" voice listen >/dev/null 2>&1 &
  BG=$!
  wait_called "pactl set-source-output-mute 76 1"
  for i in $(seq 1 60); do [ -s "$PAREC_PID" ] && break; sleep 0.05; done
  local t0=$SECONDS rc=0
  kill -INT "$BG"
  wait "$BG" || rc=$?
  BG=""
  ((SECONDS - t0 < 5))
  [ "$rc" -eq 130 ]
  assert_called "pactl set-source-output-mute 75 0"
  assert_called "pactl set-source-output-mute 76 0"
  not_running "$PAREC_PID"
}

@test "recogniser failure: Vesktop unmuted, OSD, no ding, exit 1" {
  vesktop_streams
  echo 1 >"$FX/recognise.rc"
  run "$BASS" voice listen
  [ "$status" -eq 1 ]
  assert_called "pactl set-source-output-mute 75 0"
  assert_called "pactl set-source-output-mute 76 0"
  assert_called "$OSD bass-voice Bass couldn't listen"
  no_ding
  not_called "systemctl"
}

@test "recogniser not set up (no model / no Vosk): Vesktop unmuted, says what is missing" {
  vesktop_streams
  echo 3 >"$FX/recognise.rc"
  run "$BASS" voice listen
  [ "$status" -eq 3 ]
  assert_called "pactl set-source-output-mute 75 0"
  assert_called "$OSD bass-voice Voice control isn't set up (bass-voice-model, python-vosk)"
}

@test "a recogniser that never ends is stopped at the time limit; Vesktop unmuted" {
  vesktop_streams
  : >"$FX/recognise.hold"
  export BASS_VOICE_TIMEOUT=1
  local t0=$SECONDS
  run "$BASS" voice listen
  ((SECONDS - t0 < 5))
  [ "$status" -eq 1 ]
  assert_called "pactl set-source-output-mute 75 0"
  not_running "$PAREC_PID"
}

@test "a Vesktop stream that appears while Bass listens is muted too, and unmuted after" {
  : >"$FX/recognise.hold"
  export BASS_VOICE_TIMEOUT=2
  "$BASS" voice listen >/dev/null 2>&1 &
  BG=$!
  wait_called "parec --device=@DEFAULT_SOURCE@ --rate=16000 --channels=1 --format=s16le --raw --latency-msec=100 --client-name=Bass --stream-name=Bass voice"
  vesktop_streams
  wait_called "pactl set-source-output-mute 75 1"
  wait "$BG" || true
  BG=""
  assert_called "pactl set-source-output-mute 75 0"
}

@test "Vesktop streams can't be listed or muted: Bass does not listen" {
  vesktop_streams
  echo 1 >"$FX/pactl.list.rc"
  run "$BASS" voice listen
  [ "$status" -eq 1 ]
  not_called "parec"
  assert_called "$OSD bass-voice Couldn't mute Discord, not listening"
  rm -f "$FX/pactl.list.rc"
  : >"$BASS_TEST_LOG"
  echo 1 >"$FX/pactl.mute.rc"
  run "$BASS" voice listen
  [ "$status" -eq 1 ]
  not_called "parec"
}

@test "streams left muted by a listen that was killed hard are unmuted by the next tap" {
  mkdir -p "$RT/listen.Ab12Cd"
  : >"$RT/listen.Ab12Cd/pcm"
  # 75 and 76 are still muted Vesktop streams; 80 (Zen) and 90 (gone) are
  # not Bass's to touch any more
  printf '75\n76\n80\n90\n' >"$RT/voice.muted"
  cat >"$FX/source-outputs.json" <<'J'
[
 {"index": 75, "mute": true, "properties": {"application.name": "Vesktop", "application.process.binary": "vesktop"}},
 {"index": 76, "mute": true, "properties": {"application.process.binary": "vesktop"}},
 {"index": 80, "mute": true, "properties": {"application.name": "Zen", "application.process.binary": "zen"}}
]
J
  echo none >"$FX/heard"
  run "$BASS" voice listen
  assert_called "pactl set-source-output-mute 75 0"
  assert_called "pactl set-source-output-mute 76 0"
  not_called "set-source-output-mute 80"
  not_called "set-source-output-mute 90"
  [ "$(line_of "pactl set-source-output-mute 75 0")" -lt "$(line_of "parec ")" ]
  [ ! -e "$RT/voice.muted" ]
  # the killed tap's recording dir is cleaned up as well
  [ -z "$(find "$RT" -maxdepth 1 -name 'listen.*')" ]
}

@test "an unmute that fails keeps the id for the next tap" {
  vesktop_streams
  echo none >"$FX/heard"
  echo 1 >"$FX/pactl.unmute.rc"
  run "$BASS" voice listen
  assert_called "pactl set-source-output-mute 75 0"
  [ "$(cat "$RT/voice.muted")" = "$(printf '75\n76')" ]
  # next tap: both still muted Vesktop streams, unmute works again
  rm -f "$FX/pactl.unmute.rc"
  sed -i 's/"mute": false/"mute": true/' "$FX/source-outputs.json"
  : >"$BASS_TEST_LOG"
  run "$BASS" voice listen
  assert_called "pactl set-source-output-mute 75 0"
  assert_called "pactl set-source-output-mute 76 0"
  [ ! -e "$RT/voice.muted" ]
}

@test "a second listen while one runs exits 0 and does nothing" {
  command -v flock >/dev/null || skip "flock not installed"
  mkdir -p "$RT"
  bash -c 'exec 9>"$1"; flock 9; exec sleep 3' _ "$RT/voice.lock" &
  BG=$!
  for _ in $(seq 40); do flock -n "$RT/voice.lock" true || break; sleep 0.05; done
  echo goodnight >"$FX/heard"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  [ ! -s "$BASS_TEST_LOG" ]
  kill "$BG"
  BG=""
}

@test "Bass, cancel with no countdown up just dings" {
  echo cancel >"$FX/heard"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  ding_played
  not_called "systemctl"
  not_called "org.kde.Shutdown"
}

# ---- on / off / status ---------------------------------------------------------------

@test "voice off writes the user override kglobalacceld honours, and drops the live shortcut" {
  run "$BASS" voice off
  [ "$status" -eq 0 ]
  [ -f "$OVR" ]
  grep -qx 'NoDisplay=true' "$OVR"
  grep -qx 'Type=Application' "$OVR"
  grep -qx 'X-KDE-Shortcuts=' "$OVR"
  assert_called "busctl --user call org.kde.kglobalaccel /component/org_bass_voice_desktop org.kde.kglobalaccel.Component cleanUp"
  run "$BASS" voice status --json
  [ "$(jq -r .enabled <<<"$output")" = false ]
}

@test "voice off: the key does nothing (listen refuses quietly, never opens the mic)" {
  "$BASS" voice off
  : >"$BASS_TEST_LOG"
  echo goodnight >"$FX/heard"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  [ ! -s "$BASS_TEST_LOG" ]
}

@test "voice on removes the override and registers the shortcut again (as System Settings does)" {
  "$BASS" voice off
  : >"$BASS_TEST_LOG"
  run "$BASS" voice on
  [ "$status" -eq 0 ]
  [ ! -e "$OVR" ]
  assert_called "busctl --user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel doRegister as 4 org.bass.voice.desktop  Talk to Bass "
  assert_called "busctl --user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel unregister ss org.bass.voice.desktop "
  run "$BASS" voice status --json
  [ "$(jq -r .enabled <<<"$output")" = true ]
}

@test "voice on/off work without a Plasma session (busctl failing)" {
  echo "1 *" >"$FX/busctl.rc"
  run "$BASS" voice off
  [ "$status" -eq 0 ]
  [ -f "$OVR" ]
  run "$BASS" voice on
  [ "$status" -eq 0 ]
  [ ! -e "$OVR" ]
}

@test "voice on keeps a desktop file of the owner's own (not a Bass override)" {
  mkdir -p "$(dirname "$OVR")"
  printf '[Desktop Entry]\nType=Application\nName=Talk to Bass\nExec=bass voice listen\nX-KDE-Shortcuts=Meta+V\n' >"$OVR"
  run "$BASS" voice status --json
  [ "$(jq -r .enabled <<<"$output")" = true ]
  [ "$(jq -r .key <<<"$output")" = Meta+V ]
  run "$BASS" voice on
  [ -f "$OVR" ]
}

@test "voice status --json: enabled, key, model, listening" {
  run "$BASS" voice status --json
  [ "$status" -eq 0 ]
  jq -e . <<<"$output" >/dev/null
  [ "$(jq -r .enabled <<<"$output")" = true ]
  [ "$(jq -r .key <<<"$output")" = Meta+Z ]
  [ "$(jq -r .model <<<"$output")" = false ]
  [ "$(jq -r .listening <<<"$output")" = false ]
  jq -e '.vosk | type == "boolean"' <<<"$output"
  mkdir -p "$BASS_ROOT/usr/share/bass/voice/model/conf" "$BASS_ROOT/usr/share/bass/voice/model/am"
  : >"$BASS_ROOT/usr/share/bass/voice/model/am/final.mdl"
  : >"$BASS_ROOT/usr/share/bass/voice/model/conf/model.conf"
  run "$BASS" voice status --json
  [ "$(jq -r .model <<<"$output")" = true ]
  run "$BASS" voice status
  [[ "$output" == *"Voice control: on (Meta+Z)"* ]]
}

@test "voice status shows a key the owner changed in System Settings" {
  echo "Meta+Shift+V" >"$FX/kreadconfig6"
  run "$BASS" voice status --json
  [ "$(jq -r .key <<<"$output")" = Meta+Shift+V ]
  assert_called "kreadconfig6 --file kglobalshortcutsrc --group services --group org.bass.voice.desktop --key _launch"
}

@test "voice usage" {
  run "$BASS" voice
  [ "$status" -eq 2 ]
  [[ "$output" == *listen* && "$output" == *shutdown* && "$output" == *status* ]]
}

# ---- shipped files ---------------------------------------------------------------------

@test "the voice shortcut: Meta+Z runs bass voice listen, only in kglobalaccel/ (so voice off works)" {
  local f="$BASS_REPO_DIR/packages/bass-cli/kglobalaccel/org.bass.voice.desktop"
  [ -f "$f" ]
  grep -qx 'Type=Application' "$f"
  grep -qx 'Exec=bass voice listen' "$f"
  grep -qx 'X-KDE-Shortcuts=Meta+Z' "$f"
  grep -qx 'Icon=bass-voice' "$f"
  grep -qx 'StartupNotify=false' "$f"
  if grep -qi '^NoDisplay=true' "$f"; then return 1; fi
  if command -v desktop-file-validate >/dev/null; then desktop-file-validate "$f"; fi
  local pb="$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  grep -qF '"$src/kglobalaccel/org.bass.voice.desktop" "$pkgdir/usr/share/kglobalaccel/org.bass.voice.desktop"' "$pb"
  # never in applications/: kglobalacceld would pick that copy up whatever the override says
  if grep -q 'applications/org.bass.voice.desktop' "$pb"; then return 1; fi
  grep -qF '"$src/libexec/bass-voice-recognise" "$pkgdir/usr/lib/bass/bass-voice-recognise"' "$pb"
}

@test "nothing new always-on: no service, timer, socket or autostart for voice" {
  local f
  for f in "$BASS_REPO_DIR"/packages/*/files.manifest; do
    if grep -i 'voice' "$f" | grep -Ei 'systemd|autostart|\.service|\.timer|\.socket|dbus-1'; then return 1; fi
  done
  if grep -Ei 'voice' "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD" | grep -Ei 'systemd|autostart|\.service|\.timer|\.socket|dbus-1'; then return 1; fi
  local m="$BASS_REPO_DIR/packages/aur/bass-voice-model/PKGBUILD"
  if grep -Ei 'systemd|autostart|\.service|\.timer|\.socket|^install=' "$m"; then return 1; fi
  # no voice unit files anywhere in the repo
  [ -z "$(find "$BASS_REPO_DIR/packages" -iname '*voice*' \( -name '*.service' -o -name '*.timer' -o -name '*.socket' \))" ]
  # the shortcut file starts nothing at login
  if grep -Ei 'autostart|X-KDE-Autostart|OnlyShowIn' "$BASS_REPO_DIR/packages/bass-cli/kglobalaccel/org.bass.voice.desktop"; then return 1; fi
}

@test "the voice model package: vosk-model-small-en-us-0.15, pinned, Apache-2.0, to /usr/share/bass/voice/model" {
  local m="$BASS_REPO_DIR/packages/aur/bass-voice-model/PKGBUILD"
  [ -f "$m" ]
  grep -qx 'pkgname=bass-voice-model' "$m"
  grep -qx "license=('Apache-2.0')" "$m"
  grep -qx "arch=('any')" "$m"
  grep -qF 'https://alphacephei.com/vosk/models/vosk-model-small-en-us-${pkgver}.zip' "$m"
  grep -qx 'pkgver=0.15' "$m"
  grep -qF "sha256sums=('30f26242c4eb449f948e42cb302dd7a686cb29a3423a8367f99ff41780942498')" "$m"
  grep -qF '/usr/share/bass/voice/model' "$m"
  # offline: the model is installed, never downloaded at run time
  grep -qF 'BASS_VOICE_MODEL' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-voice-recognise"
  grep -qF '/usr/share/bass/voice/model' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-voice-recognise"
}

@test "the package installs everything bass voice runs" {
  local f
  for f in bass-voice-recognise bass-voice-open bass-voice-vacuum bass-voice-teach bass_voice_targets.py bass_voice_learn.py; do
    [ -f "$BASS_REPO_DIR/packages/bass-cli/libexec/$f" ]
    grep -qF "/usr/lib/bass/$f" "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  done
}

@test "bass-meta pulls in python-vosk (Arch extra) and bass-voice-model" {
  local meta="$BASS_REPO_DIR/packages/bass-meta/PKGBUILD"
  grep -q "'python-vosk'" "$meta"
  grep -q "'bass-voice-model'" "$meta"
  grep -qw python-vosk "$BASS_REPO_DIR/scripts/check-meta.sh"
  grep -qw bass-voice-model "$BASS_REPO_DIR/scripts/check-meta.sh"
  # python-vosk comes from Arch extra: no AUR mirror of it
  [ ! -e "$BASS_REPO_DIR/packages/aur/python-vosk" ]
  [ ! -e "$BASS_REPO_DIR/packages/aur/vosk-api" ]
}

@test "zsh completion knows bass voice" {
  local c="$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
  grep -qE '^modules=\(.*\bvoice\b' "$c"
  grep -qF 'voice "listen open games teach vacuum shutdown status on off"' "$c"
}

@test "voice.sh and the recogniser pass their linters" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/voice.sh" "$BASS_REPO_DIR/packages/bass-cli/lib/ma3.sh"
  python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-voice-recognise"
}

# ---- "Bass, open ..." (names, the "Which one?" list, the vacuum) -------------------

# open_setup: two packs and Deadlock; an opener, a list window and a vacuum
# helper that only log. $FX/heard.N is what the Nth listen hears.
open_setup() {
  export BASS_LIBEXEC="$BASS_REPO_DIR/packages/bass-cli/libexec"
  local d="$BASS_ROOT/home/tester" i
  mkdir -p "$d/.local/share/Steam/steamapps"
  printf '"AppState"\n{\n "appid" "1422450"\n "name" "Deadlock"\n}\n' >"$d/.local/share/Steam/steamapps/appmanifest_1422450.acf"
  for i in "gw:The Great Work" "sky:SkyFactory 4"; do
    mkdir -p "$d/Documents/curseforge/minecraft/Instances/${i%%:*}"
    printf '{"name": "%s"}' "${i#*:}" >"$d/Documents/curseforge/minecraft/Instances/${i%%:*}/minecraftinstance.json"
  done
  cat >"$FB/recognise" <<'X'
#!/usr/bin/env bash
printf '%s\n' "recognise $*" >>"$BASS_TEST_LOG"
n=$(($(cat "$BASS_STUB_FIXTURES/n" 2>/dev/null || echo 0) + 1)); echo $n >"$BASS_STUB_FIXTURES/n"
[ -f "$BASS_STUB_FIXTURES/heard.$n" ] || exec sleep 30
cat "$BASS_STUB_FIXTURES/heard.$n"
X
  cat >"$FB/opener" <<'X'
#!/usr/bin/env bash
printf '%s\n' "opener $*" >>"$BASS_TEST_LOG"
echo "a word from the opener"
X
  cat >"$FB/picker" <<'X'
#!/usr/bin/env bash
printf '%s\n' "picker rows $(cut -f1 "$2" | tr '\n' ' ')" >>"$BASS_TEST_LOG"
trap 'printf "%s\n" "picker closed" >>"$BASS_TEST_LOG"; exit 143' TERM
if [ -f "$BASS_STUB_FIXTURES/click" ]; then sleep 0.5; cat "$BASS_STUB_FIXTURES/click" >"$4"; exit 0; fi
[ -f "$BASS_STUB_FIXTURES/escape" ] && { sleep 0.5; exit 1; }
for _ in $(seq 100); do sleep 0.1; done
X
  cat >"$FB/vacuum" <<'X'
#!/usr/bin/env bash
printf '%s\n' "vacuum $1" >>"$BASS_TEST_LOG"
trap 'printf "%s\n" "vacuum goes on" >>"$BASS_TEST_LOG"; exit 0' TERM
sleep 0.3; printf '%s\n' "vacuum quiet" >>"$BASS_TEST_LOG"; echo paused
while kill -0 "$2" 2>/dev/null; do sleep 0.05; done
X
  chmod +x "$FB/recognise" "$FB/opener" "$FB/picker" "$FB/vacuum"
  export BASS_VOICE_OPEN="$FB/opener" BASS_VOICE_PICK="$FB/picker" BASS_VOICE_VACUUM="$FB/vacuum"
}

line_of() { grep -nF -- "$1" "$BASS_TEST_LOG" | head -n1 | cut -d: -f1; }

@test "open: one match opens straight away, with what the opener says on screen" {
  open_setup
  printf 'open\t-\tsteam:1422450\n' >"$FX/heard.1"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  assert_called "opener steam:1422450 -"
  assert_called "$OSD bass-voice Opening Deadlock"
  assert_called "$OSD bass-voice a word from the opener"
  not_called "picker"
}

@test "open: the option (vanilla) reaches the opener" {
  open_setup
  printf 'open\tvanilla\tsteam:1422450\n' >"$FX/heard.1"
  run "$BASS" voice listen
  assert_called "opener steam:1422450 vanilla"
}

@test "open: several matches show the list, and a said name opens and closes it" {
  open_setup
  printf 'open\t-\tcf:gw\tcf:sky\n' >"$FX/heard.1"
  echo none >"$FX/heard.2"
  printf 'open\t-\tcf:sky\n' >"$FX/heard.3"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  assert_called "picker rows cf:gw cf:sky "
  assert_called "recognise --pick cf:gw cf:sky"
  assert_called "opener cf:sky -"
  wait_called "picker closed"
}

@test "open: a click on the list opens without waiting for a voice" {
  open_setup
  printf 'open\t-\tcf:gw\tcf:sky\n' >"$FX/heard.1"
  echo cf:gw >"$FX/click"
  run timeout 10 "$BASS" voice listen
  [ "$status" -eq 0 ]
  assert_called "opener cf:gw -"
}

@test "open: Esc on the list, or saying cancel, opens nothing" {
  open_setup
  printf 'open\t-\tcf:gw\tcf:sky\n' >"$FX/heard.1"
  touch "$FX/escape"
  run timeout 10 "$BASS" voice listen
  [ "$status" -eq 0 ]
  not_called "opener"
  rm "$FX/escape" "$FX/n"
  echo cancel >"$FX/heard.2"
  run timeout 10 "$BASS" voice listen
  [ "$status" -eq 0 ]
  not_called "opener"
  [ ! -e "$RT/voice.cancel" ]
}

@test "vacuum: quiet before Bass listens, and goes on before the game opens" {
  open_setup
  mkdir -p "$BASS_ROOT/home/tester/.local/share/bass"
  echo '{}' >"$BASS_ROOT/home/tester/.local/share/bass/vacuum.json"
  printf 'open\t-\tcf:gw\tcf:sky\n' >"$FX/heard.1"
  printf 'open\t-\tcf:sky\n' >"$FX/heard.2"
  run "$BASS" voice listen
  [ "$status" -eq 0 ]
  wait_called "vacuum goes on"
  [ "$(line_of 'vacuum quiet')" -lt "$(line_of 'recognise ')" ]
  [ "$(line_of 'recognise --pick')" -lt "$(line_of 'vacuum goes on')" ]
  [ "$(grep -c '^vacuum goes on' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "vacuum: goes on even if listening is killed outright" {
  open_setup
  mkdir -p "$BASS_ROOT/home/tester/.local/share/bass"
  echo '{}' >"$BASS_ROOT/home/tester/.local/share/bass/vacuum.json"
  "$BASS" voice listen &
  BG=$!
  wait_called "vacuum quiet"
  local vac
  vac="$(pgrep -f "$FB/vacuum hold" | head -n1)"
  kill -KILL "$BG"
  for _ in $(seq 40); do kill -0 "$vac" 2>/dev/null || break; sleep 0.1; done
  ! kill -0 "$vac" 2>/dev/null
}

@test "vacuum: not set up costs nothing" {
  open_setup
  echo none >"$FX/heard.1"
  run "$BASS" voice listen
  not_called "vacuum"
  not_called "One second"
}

@test "bass voice open <name> and games work by typing" {
  open_setup
  run "$BASS" voice open deadlock vanilla
  [ "$status" -eq 0 ]
  assert_called "opener steam:1422450 vanilla"
  run "$BASS" voice open minecraft
  [ "$status" -eq 1 ]
  [[ "$output" == *"Which one?"*"The Great Work"*"SkyFactory 4"* ]]
  run "$BASS" voice open "no such thing"
  [ "$status" -eq 1 ]
  run "$BASS" voice games
  [[ "$output" == *"Deadlock"*"Steam"* ]]
}

@test "teach: Discord muted and the vacuum quiet only during the lessons, then back" {
  open_setup
  vesktop_streams
  mkdir -p "$BASS_ROOT/home/tester/.local/share/bass"
  echo '{}' >"$BASS_ROOT/home/tester/.local/share/bass/vacuum.json"
  cat >"$FB/teach" <<'X'
#!/usr/bin/env bash
printf '%s\n' "teacher $BASS_VOICE_SOURCE $*" >>"$BASS_TEST_LOG"
[ -f "$BASS_STUB_FIXTURES/teach.hold" ] && exec sleep 30
exit 0
X
  chmod +x "$FB/teach"
  export BASS_VOICE_TEACH="$FB/teach" BASS_VOICE_TEACH_WINDOW="$FB/teachwin"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "teach window $*" >>"$BASS_TEST_LOG"\n' >"$FB/teachwin"
  chmod +x "$FB/teachwin"
  run "$BASS" voice teach "The Great Work"
  assert_called "teach window The Great Work"
  not_called "vacuum"
  not_called "set-source-output-mute"
  printf '1\t%s\n' "$GOXLR_MIC" >"$FX/sources"
  run "$BASS" voice teach-run "The Great Work"
  [ "$status" -eq 0 ]
  assert_called "teacher $GOXLR_MIC run The Great Work"
  wait_called "vacuum goes on"
  [ "$(line_of 'set-source-output-mute 75 1')" -lt "$(line_of 'teacher ')" ]
  [ "$(line_of 'teacher ')" -lt "$(line_of 'set-source-output-mute 75 0')" ]
  # closed half way: everything back too
  : >"$BASS_TEST_LOG"
  touch "$FX/teach.hold"
  "$BASS" voice teach-run &
  BG=$!
  wait_called "teacher $GOXLR_MIC run"
  kill -TERM "$BG"
  wait "$BG" || true
  assert_called "pactl set-source-output-mute 75 0"
  wait_called "vacuum goes on"
}

@test "teach --offer: once, after the welcome tour, and never if taught or switched off" {
  open_setup
  local st="$BASS_ROOT/home/tester/.local/state/bass" m="$BASS_ROOT/usr/share/bass/voice/model"
  export BASS_VOICE_TEACH_WINDOW="$FB/teachwin"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "teach window $*" >>"$BASS_TEST_LOG"\n' >"$FB/teachwin"
  chmod +x "$FB/teachwin"
  python3 -I -c 'import importlib.util, sys; sys.exit(importlib.util.find_spec("vosk") is None)' || skip "vosk not installed"
  mkdir -p "$m/am" "$m/conf" "$st"
  touch "$m/am/final.mdl" "$m/conf/model.conf"
  run "$BASS" voice teach --offer
  not_called "teach window"
  touch "$st/welcome-done"
  "$BASS" voice off
  run "$BASS" voice teach --offer
  not_called "teach window"
  "$BASS" voice on
  run "$BASS" voice teach --offer
  [ "$status" -eq 0 ]
  assert_called "teach window --offer"
  : >"$BASS_TEST_LOG"
  run "$BASS" voice teach --offer
  not_called "teach window"
  rm "$st/voice-offered"
  mkdir -p "$BASS_ROOT/home/tester/.local/share/bass"
  echo '{"names": {}}' >"$BASS_ROOT/home/tester/.local/share/bass/voice-learned.json"
  run "$BASS" voice teach --offer
  not_called "teach window"
  grep -qx 'Exec=bass voice teach --offer' "$BASS_REPO_DIR/packages/bass-controlcenter/org.bass.voiceteach.autostart.desktop"
}

@test "teach status and forget" {
  open_setup
  local f="$BASS_ROOT/home/tester/.local/share/bass/voice-learned.json"
  mkdir -p "${f%/*}"
  echo '{"names": {"dead luck": "dead lock"}}' >"$f"
  run "$BASS" voice teach status
  [[ "$output" == *"1 thing learned"* ]]
  run "$BASS" voice teach forget
  [ ! -e "$f" ]
}
