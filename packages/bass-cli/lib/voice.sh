#!/usr/bin/env bash
# bass voice listen | open <name> | games | teach [name|forget] |
# vacuum [setup|forget] | shutdown |
# status [--json] | on | off - Talk to Bass.
# shellcheck shell=bash
#
# Tap to talk: the global shortcut (Meta+Z, /usr/share/kglobalaccel/
# org.bass.voice.desktop, read by Plasma's kglobalacceld) runs `bass voice
# listen`. Nothing runs in the background: no service, no timer, no
# autostart, no always-open microphone. Each tap:
#   1. does nothing if voice control is off or another tap is still listening
#      ($XDG_RUNTIME_DIR/bass/voice.lock);
#   2. shows Plasma's OSD "Listening…" (bass-voice icon);
#   3. mutes Vesktop's microphone streams (pactl set-source-output-mute <id> 1;
#      application.name or application.process.binary "vesktop", any case), so
#      Discord cannot hear the owner talk to Bass. Only streams that were not
#      muted already, and only those are unmuted again: on every exit (trap
#      EXIT/INT/TERM/HUP), and, if `listen` was killed outright, by the next
#      tap ($XDG_RUNTIME_DIR/bass/voice.muted). A Vesktop stream that opens
#      while Bass listens is muted too. If Vesktop's streams cannot be listed
#      or muted, Bass does not listen;
#   4. records 16 kHz mono from the GoXLR Chat Mic (the Headset source, as in
#      the Bass GoXLR routing; the default source without a GoXLR) with parec;
#      bass-voice-recognise stops after 0.8 s of silence once speech started,
#      or at 5 s, and recognises offline with Vosk and the Bass grammar;
#   5. on a command: the low bass ding (bass-voice-ok), then
#        goodnight  "Bass, goodnight"       systemctl suspend
#        shutdown   "Bass, kill frequency"  bass voice shutdown (below)
#        cancel     "Bass, cancel"          stops a shutdown countdown
#        open       "Bass, open <name>"     (also play, launch, start) opens it
#                   with bass-voice-open. Names come from what is installed now
#                   (bass_voice_targets.py). If it fits several things ("Bass,
#                   open Minecraft"), the "Which one?" list comes up
#                   (bass_cc.voicepick) and Bass keeps listening for a name or
#                   a number until one is left.
#      on nothing: OSD "Didn't catch that", no ding. Bass never talks back.
#
# bass voice teach: the owner says each phrase three times (the window is
# bass_cc.voiceteach, the work is bass-voice-teach) and Bass keeps which wrong
# words it hears for them. Those only ever open things: sleep, shutdown and
# cancel stay exactly their own words.
#
# The robot vacuum (once set up with `bass voice vacuum setup`): if it is
# cleaning, bass-voice-vacuum pauses it at the tap and lets it go on when
# listening is over, the "Which one?" list included. Bass waits for it 2 s at
# most, then listens anyway.
#
# bass voice shutdown: refuses while grandMA3 runs (OSD + notification "Save
# your show and close grandMA3 first"). Else the countdown window
# (bass_cc.countdown: 10 s, always on top, not fullscreen; any key, a click,
# Cancel or "Bass, cancel" stop it; a window that fails to show never shuts
# down), then `steam -shutdown` (only if Steam runs; waits up to 20 s for it
# to exit), then Plasma's own shutdown (org.kde.Shutdown.logoutAndShutdown,
# which closes the other apps cleanly); systemctl poweroff only if Plasma's
# shutdown cannot be reached. One countdown at a time.
#
# bass voice off|on: kglobalacceld (kglobalacceld master,
# GlobalShortcutsRegistry::loadSettings) reads kglobalaccel/*.desktop from
# ~/.local/share first, then /usr/share, and skips a file with NoDisplay=true.
# `off` writes such a user copy of org.bass.voice.desktop (which hides the
# system one at the next login) and drops the live shortcut now, the way
# System Settings' Shortcuts page removes one (the component's cleanUp() over
# D-Bus). `on` removes the copy and registers it again now, the way the
# Shortcuts page adds an application (doRegister of a dummy action, then
# unregister). The voice desktop file is deliberately not in applications/:
# kglobalacceld also loads every application with X-KDE-Shortcuts, which no
# override in kglobalaccel/ would stop. A key that is off does nothing anyway:
# `listen` checks the override before it opens anything.
#
# Test hooks: BASS_VOICE_RECOGNISE (the recogniser), BASS_VOICE_COUNTDOWN (the
# countdown command), BASS_VOICE_TIMEOUT (whole listen, s), BASS_VOICE_STEAM_WAIT
# (s), BASS_VOICE_PICK (the list window), BASS_VOICE_OPEN (the opener),
# BASS_VOICE_VACUUM (the vacuum helper), BASS_VOICE_DING_WAIT (s before suspending, so the ding is heard).

# shellcheck source=packages/bass-cli/lib/sound.sh
. "${BASS_LIB:-/usr/lib/bass}/sound.sh" 2>/dev/null || bass_sound_play() { :; }
# shellcheck source=packages/bass-cli/lib/ma3.sh
. "${BASS_LIB:-/usr/lib/bass}/ma3.sh"

_VOICE_DESKTOP=org.bass.voice.desktop
_VOICE_ICON=bass-voice
_VOICE_GOXLR_MIC=alsa_input.usb-TC-Helicon_GoXLRMini-00.HiFi__Headset__source
_VOICE_MODEL=/usr/share/bass/voice/model

_voice_rt() { bass_path "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bass"; }

_voice_override() {
  bass_path "${XDG_DATA_HOME:-$HOME/.local/share}/kglobalaccel/$_VOICE_DESKTOP"
}

# _voice_enabled: exit 1 if `bass voice off` turned it off (a Bass override
# with NoDisplay=true; a desktop file of the owner's own does not count).
_voice_enabled() {
  local f
  f="$(_voice_override)"
  ! { [[ -f "$f" ]] && grep -qx 'NoDisplay=true' "$f"; }
}

_voice_key() {
  local k="" f
  k="$(kreadconfig6 --file kglobalshortcutsrc --group services --group "$_VOICE_DESKTOP" --key _launch 2>/dev/null)"
  if [[ -z "$k" ]]; then
    for f in "$(_voice_override)" "$(bass_path "/usr/share/kglobalaccel/$_VOICE_DESKTOP")"; do
      [[ -f "$f" ]] || continue
      k="$(sed -n 's/^X-KDE-Shortcuts=//p' "$f" | head -n1)"
      break
    done
  fi
  printf '%s\n' "${k:-none}"
}

_voice_osd() { bass_osd "$_VOICE_ICON" "$1"; }

_voice_notify() {
  command -v notify-send >/dev/null 2>&1 || return 0
  env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 10 notify-send --app-name=Bass --icon=bass-voice "$1" "$2" \
    </dev/null >/dev/null 2>&1 || true
}

# _voice_busctl <args>: kglobalacceld over the session bus; never fails.
_voice_busctl() {
  command -v busctl >/dev/null 2>&1 || return 0
  timeout 5 busctl --user call org.kde.kglobalaccel "$@" </dev/null >/dev/null 2>&1 || true
}

# ---- Vesktop's microphone ------------------------------------------------------

# _voice_vesktop_ids [muted]: the index of every Vesktop capture stream that
# is not muted (with "muted": that is muted). Exit 1 if the streams could not
# be listed.
_voice_vesktop_ids() {
  local json want=false
  [[ "${1:-}" == muted ]] && want=true
  json="$(pactl -f json list source-outputs 2>/dev/null)" || return 1
  jq -r --argjson want "$want" '.[]
    | select([.properties["application.name"], .properties["application.process.binary"]]
             | map((. // "") | ascii_downcase) | any(. == "vesktop"))
    | select((.mute == true) == $want) | .index' <<<"$json"
}

# _voice_mute_vesktop: mute Vesktop's unmuted capture streams, recording each
# in voice.muted first (so it is unmuted even if this process is killed).
# Exit 1 if a stream could not be listed or muted.
_voice_mute_vesktop() {
  local rt ids id
  rt="$(_voice_rt)"
  ids="$(_voice_vesktop_ids)" || return 1
  for id in $ids; do
    [[ "$id" =~ ^[0-9]+$ ]] || continue
    grep -qx "$id" "$rt/voice.muted" 2>/dev/null && continue
    echo "$id" >>"$rt/voice.muted" || return 1
    pactl set-source-output-mute "$id" 1 >/dev/null 2>&1 || return 1
  done
  return 0
}

# _voice_unmute [leftover]: unmute what Bass muted. An id whose unmute fails
# stays in voice.muted for the next tap. With "leftover" (ids a killed tap
# left behind), only an id that is still a muted Vesktop stream is unmuted
# (any other is dropped: it is gone, or not Bass's to touch any more); if the
# streams cannot be listed, the file is kept for the next tap.
_voice_unmute() {
  local rt id failed="" muted=""
  rt="$(_voice_rt)"
  [[ -f "$rt/voice.muted" ]] || return 0
  if [[ "${1:-}" == leftover ]]; then
    muted="$(_voice_vesktop_ids muted)" || return 0
  fi
  while IFS= read -r id; do
    [[ "$id" =~ ^[0-9]+$ ]] || continue
    if [[ "${1:-}" == leftover ]] && ! grep -qxF "$id" <<<"$muted"; then
      continue
    fi
    pactl set-source-output-mute "$id" 0 >/dev/null 2>&1 || failed+="$id"$'\n'
  done <"$rt/voice.muted"
  if [[ -n "$failed" ]]; then
    printf "%s" "$failed" >"$rt/voice.muted"
  else
    rm -f "$rt/voice.muted"
  fi
}

# ---- listen ----------------------------------------------------------------------

_voice_source() {
  if pactl list short sources 2>/dev/null | cut -f2 | grep -qxF "$_VOICE_GOXLR_MIC"; then
    printf '%s\n' "$_VOICE_GOXLR_MIC"
  else
    printf '%s\n' "@DEFAULT_SOURCE@"
  fi
}

_VOICE_PAREC=""
_VOICE_RECOG=""
_VOICE_TMP=""
_VOICE_VACUUM=""
_VOICE_WINDOW=""
_VOICE_LOCK=""
_VOICE_HEARD=""

_voice_lib() { printf '%s\n' "${BASS_LIBEXEC:-/usr/lib/bass}/$1"; }

# ---- the vacuum ------------------------------------------------------------------

_voice_vacuum_set_up() { [[ -f "$(bass_path "${XDG_DATA_HOME:-$HOME/.local/share}/bass/vacuum.json")" ]]; }

# _voice_vacuum_hold: pause the vacuum if it is cleaning. Returns as soon as it
# is quiet (or was not cleaning), after 2 s at the latest. The helper lets it
# go on when _voice_stop ends it, or when this process is gone.
_voice_vacuum_hold() {
  local t0
  _voice_vacuum_set_up || return 0
  _voice_osd "One second…"
  "${BASS_VOICE_VACUUM:-$(_voice_lib bass-voice-vacuum)}" hold "$$" >"$_VOICE_TMP/vacuum" 2>/dev/null \
    </dev/null {_VOICE_LOCK}>&- &
  _VOICE_VACUUM=$!
  t0="$(_voice_now_ms)"
  while [[ ! -s "$_VOICE_TMP/vacuum" ]] && kill -0 "$_VOICE_VACUUM" 2>/dev/null; do
    (($(_voice_now_ms) - t0 > 2000)) && break
    sleep 0.05
  done
}

# _voice_stop: end the recording and recognition, unmute Vesktop, let the
# vacuum go on, close the list. Idempotent; runs on every way out of listen.
_voice_stop() {
  local p
  for p in "$_VOICE_PAREC" "$_VOICE_RECOG" "$_VOICE_VACUUM" "$_VOICE_WINDOW"; do
    [[ -n "$p" ]] && kill "$p" 2>/dev/null
  done
  _VOICE_PAREC=""
  _VOICE_RECOG=""
  _VOICE_VACUUM=""
  _VOICE_WINDOW=""
  _voice_unmute
  [[ -n "$_VOICE_TMP" ]] && rm -rf "$_VOICE_TMP"
  _VOICE_TMP=""
}

# milliseconds (EPOCHREALTIME's decimal mark follows the locale)
_voice_now_ms() { local t="${EPOCHREALTIME//[.,]/}"; printf '%s\n' "$((10#${t:0:-3}))"; }

# _voice_hear [recogniser args]: record and recognise once; the answer in
# _VOICE_HEARD. Returns the recogniser's exit code, 124 if it got stuck, 125 if
# the list window closed meanwhile (picked by hand, or cancelled).
_voice_hear() {
  local src t0 limit rc=0
  _VOICE_HEARD=""
  src="$(_voice_source)"
  rm -f "$_VOICE_TMP/pcm" "$_VOICE_TMP/out"
  mkfifo "$_VOICE_TMP/pcm" || return 1
  parec --device="$src" --rate=16000 --channels=1 --format=s16le --raw --latency-msec=100 \
    --client-name=Bass --stream-name="Bass voice" >"$_VOICE_TMP/pcm" 2>/dev/null {_VOICE_LOCK}>&- &
  _VOICE_PAREC=$!
  "${BASS_VOICE_RECOGNISE:-/usr/lib/bass/bass-voice-recognise}" "$@" <"$_VOICE_TMP/pcm" >"$_VOICE_TMP/out" {_VOICE_LOCK}>&- &
  _VOICE_RECOG=$!

  # Wait for the recogniser (it stops listening at 5 s of audio); keep Discord
  # muted for streams that open meanwhile. A hard limit covers a stuck one.
  t0="$(_voice_now_ms)"
  limit=$((${BASS_VOICE_TIMEOUT:-10} * 1000))
  while kill -0 "$_VOICE_RECOG" 2>/dev/null; do
    if (($(_voice_now_ms) - t0 > limit)); then
      rc=124
      break
    fi
    if [[ -n "$_VOICE_WINDOW" ]] && ! kill -0 "$_VOICE_WINDOW" 2>/dev/null; then
      rc=125
      break
    fi
    sleep 0.2
    _voice_mute_vesktop || true
  done
  if ((rc == 0)); then
    wait "$_VOICE_RECOG" || rc=$?
    _VOICE_HEARD="$(head -n1 "$_VOICE_TMP/out" 2>/dev/null)"
  fi
  kill "$_VOICE_PAREC" "$_VOICE_RECOG" 2>/dev/null
  _VOICE_PAREC=""
  _VOICE_RECOG=""
  return "$rc"
}

_voice_rows() { python3 -I "$(_voice_lib bass_voice_targets.py)" --names "$@"; }

# _voice_pick <id>...: the "Which one?" list, by voice, click or key. Prints
# nothing; the picked id in _VOICE_HEARD, exit 1 if none was picked.
_voice_pick() {
  local list="$_VOICE_TMP/list" out="$_VOICE_TMP/picked" rc wrc
  local -a ids=("$@") window heard
  _voice_rows "${ids[@]}" >"$list" || return 1
  if [[ -n "${BASS_VOICE_PICK:-}" ]]; then
    window=("$BASS_VOICE_PICK")
  else
    window=(python3 -I -m bass_cc.voicepick)
  fi
  env -u LD_PRELOAD -u LD_LIBRARY_PATH "${window[@]}" --list "$list" --out "$out" --seconds 60 \
    </dev/null >/dev/null 2>&1 {_VOICE_LOCK}>&- &
  _VOICE_WINDOW=$!
  for _ in 1 2 3 4 5 6; do
    _voice_hear --pick "${ids[@]}"
    rc=$?
    ((rc == 0)) || break # 125: the window is done; else: no voice, the window still works
    IFS=$'\t' read -r -a heard <<<"$_VOICE_HEARD"
    case "${heard[0]:-}" in
      cancel)
        _VOICE_HEARD=""
        return 1
        ;;
      open)
        ids=("${heard[@]:2}")
        if ((${#ids[@]} == 1)); then
          _VOICE_HEARD="${ids[0]}"
          return 0
        fi
        _voice_rows "${ids[@]}" >"$list.new" && mv -f "$list.new" "$list"
        ;;
    esac
  done
  # Quiet for a while (or no voice): the vacuum and Discord need not wait for a click.
  if [[ -n "$_VOICE_VACUUM" ]]; then
    kill "$_VOICE_VACUUM" 2>/dev/null
    _VOICE_VACUUM=""
  fi
  _voice_unmute
  wait "$_VOICE_WINDOW"
  wrc=$?
  _VOICE_WINDOW=""
  _VOICE_HEARD="$(head -n1 "$out" 2>/dev/null)"
  if ((wrc == 2)); then
    _voice_osd "Which one? Say its full name"
  fi
  [[ $wrc == 0 && -n "$_VOICE_HEARD" ]]
}

# _voice_open <id> [option]: open it; what the opener says goes on screen.
_voice_open() {
  local id="$1" option="${2:--}" name line rc lockfd="" rt
  rt="$(_voice_rt)"
  mkdir -p "$rt" || return 1
  exec {lockfd}>"$rt/voice-open.${id//[^A-Za-z0-9]/_}.lock" || return 1
  flock -n "$lockfd" || return 0 # it is being opened already
  name="$(_voice_rows "$id" | cut -f2)"
  echo "Opening ${name:-$id}"
  _voice_osd "Opening ${name:-$id}"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    echo "$line"
    _voice_osd "$line"
  done < <(
    "${BASS_VOICE_OPEN:-$(_voice_lib bass-voice-open)}" "$id" "$option" </dev/null {lockfd}>&-
    echo $? >"$rt/voice-open.rc.$$"
  )
  wait "$!" 2>/dev/null
  rc="$(cat "$rt/voice-open.rc.$$" 2>/dev/null)"
  rm -f "$rt/voice-open.rc.$$"
  exec {lockfd}>&-
  return "${rc:-1}"
}

# bass voice open <name>: the same by typing.
_voice_open_typed() {
  local text="$*" option=-
  local -a ids
  case "$text" in
    "") echo "Usage: bass voice open <name>" >&2; return 2 ;;
    *" vanilla") option=vanilla text="${text% vanilla}" ;;
    *" with shaders") option=shaders text="${text% with shaders}" ;;
  esac
  mapfile -t ids < <(python3 -I "$(_voice_lib bass_voice_targets.py)" --search "$text" | grep .)
  case ${#ids[@]} in
    0) echo "bass voice: nothing here is called \"$text\" (see: bass voice games)" >&2; return 1 ;;
    1) _voice_open "${ids[0]}" "$option" ;;
    *) echo "Which one?"; _voice_rows "${ids[@]}" | cut -f2 | sed 's/^/  /'; return 1 ;;
  esac
}

# bass voice teach [name ...] | forget | status: the "Teach Bass" window. It
# runs `bass voice teach-run` when the owner presses Start, so only then is
# Discord muted and the vacuum stopped.
# bass voice teach --offer (at login, org.bass.voiceteach.autostart.desktop):
# shows it once, after the update that brought it or, on a new install, at the
# first login after the welcome tour. Never if voice control is off or not
# installed, or Bass was taught already.
_voice_teach() {
  local offer="" mark
  case "${1:-}" in
    forget | status) "$(_voice_lib bass-voice-teach)" "$1"; return ;;
    --offer)
      mark="$(bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass")"
      [[ -e "$mark/voice-offered" || ! -e "$mark/welcome-done" ]] && return 0
      _voice_enabled && _voice_model_ok && _voice_vosk_ok || return 0
      { mkdir -p "$mark" && : >"$mark/voice-offered"; } || return 0 # never at every login
      [[ -e "$(bass_path "${XDG_DATA_HOME:-$HOME/.local/share}/bass/voice-learned.json")" ]] && return 0
      offer=--offer
      shift
      ;;
  esac
  local -a window=(python3 -I -m bass_cc.voiceteach)
  [[ -n "${BASS_VOICE_TEACH_WINDOW:-}" ]] && window=("$BASS_VOICE_TEACH_WINDOW")
  env -u LD_PRELOAD -u LD_LIBRARY_PATH "${window[@]}" ${offer:+"$offer"} "$@" </dev/null
}

# bass voice teach-run [name ...] (run by the window): the lessons, with the
# voice lock (a tap of the key meanwhile does nothing), Discord muted and the
# vacuum quiet. Ends with everything back, also when the window ends it (TERM).
_voice_teach_run() {
  local rt rc=0
  rt="$(_voice_rt)"
  mkdir -p "$rt" || return 1
  exec {_VOICE_LOCK}>"$rt/voice.lock" || return 1
  if ! flock -n "$_VOICE_LOCK"; then
    echo "Bass is listening already. Try again in a moment." >&2
    return 1
  fi
  trap '_voice_stop' EXIT
  trap '_voice_stop; exit 130' INT
  trap '_voice_stop; exit 143' TERM
  trap '_voice_stop; exit 129' HUP
  _voice_unmute leftover
  rm -rf "$rt"/listen.*
  _VOICE_TMP="$(mktemp -d "$rt/listen.XXXXXX")" || return 1
  _voice_vacuum_hold
  if ! _voice_mute_vesktop; then
    _voice_stop
    echo "Couldn't mute Discord, so Bass isn't listening." >&2
    return 1
  fi
  BASS_VOICE_SOURCE="$(_voice_source)" "${BASS_VOICE_TEACH:-$(_voice_lib bass-voice-teach)}" run "$@" \
    </dev/null {_VOICE_LOCK}>&- &
  _VOICE_RECOG=$!
  while kill -0 "$_VOICE_RECOG" 2>/dev/null; do
    sleep 0.3
    _voice_mute_vesktop || true # a call that starts meanwhile
  done
  wait "$_VOICE_RECOG" || rc=$?
  _VOICE_RECOG=""
  _voice_stop
  trap - EXIT INT TERM HUP
  exec {_VOICE_LOCK}>&-
  return "$rc"
}

_voice_vacuum() {
  case "${1:-status}" in
    setup | forget) "${BASS_VOICE_VACUUM:-$(_voice_lib bass-voice-vacuum)}" "$1" ;;
    status) if _voice_vacuum_set_up; then echo "Vacuum: stops while Bass listens"; else
      echo "Vacuum: not set up (bass voice vacuum setup)"; fi ;;
    *) echo "Usage: bass voice vacuum setup | forget | status" >&2; return 2 ;;
  esac
}

_voice_listen() {
  local rt rc=0 cmd="" option="" id=""
  local -a heard=()
  _voice_enabled || return 0
  rt="$(_voice_rt)"
  mkdir -p "$rt" || return 1
  exec {_VOICE_LOCK}>"$rt/voice.lock" || return 1
  flock -n "$_VOICE_LOCK" || return 0

  trap '_voice_stop' EXIT
  trap '_voice_stop; exit 130' INT
  trap '_voice_stop; exit 143' TERM
  trap '_voice_stop; exit 129' HUP
  _voice_unmute leftover # left muted by a listen that was killed outright
  rm -rf "$rt"/listen.* # its recording dir too (the lock says no tap is running)
  _VOICE_TMP="$(mktemp -d "$rt/listen.XXXXXX")" || return 1

  _voice_vacuum_hold
  _voice_osd "Listening…"
  if ! _voice_mute_vesktop; then
    _voice_stop
    _voice_osd "Couldn't mute Discord, not listening"
    echo "bass voice: could not mute Vesktop's microphone; not listening" >&2
    return 1
  fi

  _voice_hear || rc=$?
  cmd="$_VOICE_HEARD"
  IFS=$'\t' read -r -a heard <<<"$cmd"
  if ((rc == 0)) && [[ "${heard[0]:-}" == open ]]; then
    cmd=open option="${heard[1]}" id="${heard[2]:-}"
    if ((${#heard[@]} > 3)); then
      bass_sound_play bass-voice-ok
      if _voice_pick "${heard[@]:2}"; then id="$_VOICE_HEARD"; else cmd=dismissed; fi
    fi
  fi
  _voice_stop
  trap - EXIT INT TERM HUP
  # Done listening: let another tap in (e.g. "Bass, cancel" during the countdown).
  exec {_VOICE_LOCK}>&-

  if ((rc == 3)); then
    _voice_osd "Voice control isn't set up (bass-voice-model, python-vosk)"
    echo "bass voice: the voice model or Vosk is missing (packages bass-voice-model, python-vosk)" >&2
    return 3
  elif ((rc != 0)); then
    _voice_osd "Bass couldn't listen"
    echo "bass voice: the recogniser failed (exit $rc)" >&2
    return 1
  fi

  case "$cmd" in
    goodnight)
      echo "Heard: Bass, goodnight"
      bass_sound_play bass-voice-ok
      sleep "${BASS_VOICE_DING_WAIT:-0.8}"
      systemctl suspend
      ;;
    shutdown)
      echo "Heard: Bass, kill frequency"
      bass_sound_play bass-voice-ok
      _voice_shutdown
      ;;
    cancel)
      echo "Heard: Bass, cancel"
      bass_sound_play bass-voice-ok
      : >"$rt/voice.cancel"
      ;;
    open)
      echo "Heard: Bass, open"
      bass_sound_play bass-voice-ok
      _voice_open "$id" "$option"
      ;;
    dismissed) ;;
    *)
      _voice_osd "Didn't catch that"
      ;;
  esac
}

# ---- shutdown ----------------------------------------------------------------------

_voice_steam_running() { pgrep -u "$(id -u)" -x steam >/dev/null 2>&1; }

_voice_ma3_refuse() {
  _voice_osd "Save your show and close grandMA3 first"
  _voice_notify "grandMA3 is open" "Save your show and close grandMA3 first"
  echo "bass voice: grandMA3 is open; not shutting down. Save your show and close grandMA3 first." >&2
}

_voice_cancelled() {
  rm -f "$1"
  echo "Shutdown cancelled."
}

_voice_shutdown() {
  local rt lockfd="" cancel rc=0 i wait_s
  local -a countdown
  rt="$(_voice_rt)"
  mkdir -p "$rt" || return 1
  exec {lockfd}>"$rt/voice-shutdown.lock" || return 1
  flock -n "$lockfd" || return 0 # a countdown is already up
  if bass_ma3_running; then
    _voice_ma3_refuse
    return 1
  fi

  cancel="$rt/voice.cancel"
  rm -f "$cancel" # a "Bass, cancel" from before this countdown
  if [[ -n "${BASS_VOICE_COUNTDOWN:-}" ]]; then
    countdown=("$BASS_VOICE_COUNTDOWN")
  else
    # -I: a stray bass_cc in the current or home directory cannot stand in
    countdown=(python3 -I -m bass_cc.countdown)
  fi
  # Exit 0 only when the 10 s ran out in a window the owner could see and
  # stop. 1: cancelled (a key, a click, Cancel, "Bass, cancel"). Anything
  # else (it could not show, never got the focus, hung): no shutdown either.
  # XDG_ACTIVATION_TOKEN (from kglobalaccel's launch) is passed on, so the
  # window may take the focus.
  env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 60 "${countdown[@]}" --seconds 10 --cancel-file "$cancel" \
    --key "$(_voice_key)" </dev/null {lockfd}>&- || rc=$?
  if ((rc != 0 && rc != 1)); then
    rm -f "$cancel"
    _voice_osd "Couldn't show the countdown — not shutting down"
    echo "bass voice: the countdown window could not be shown (exit $rc); not shutting down" >&2
    return 1
  fi
  if ((rc != 0)) || [[ -e "$cancel" ]]; then
    _voice_cancelled "$cancel"
    return 0
  fi
  if bass_ma3_running; then # opened during the countdown
    _voice_ma3_refuse
    return 1
  fi

  # Steam first, so it closes its games and saves its state itself.
  if _voice_steam_running; then
    echo "Closing Steam…"
    timeout 10 steam -shutdown </dev/null >/dev/null 2>&1 {lockfd}>&-
    wait_s="${BASS_VOICE_STEAM_WAIT:-20}"
    for ((i = 0; i < wait_s * 2; i++)); do
      _voice_steam_running || break
      [[ -e "$cancel" ]] && break
      sleep 0.5
    done
  fi
  if [[ -e "$cancel" ]]; then
    _voice_cancelled "$cancel"
    return 0
  fi
  echo "Shutting down."
  env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 10 qdbus6 org.kde.Shutdown /Shutdown \
    org.kde.Shutdown.logoutAndShutdown </dev/null >/dev/null 2>&1 || systemctl poweroff
}

# ---- status / on / off ---------------------------------------------------------------

_voice_model_ok() {
  local m
  m="$(bass_path "$_VOICE_MODEL")"
  [[ -f "$m/am/final.mdl" && -f "$m/conf/model.conf" ]]
}

_voice_vosk_ok() {
  python3 -I -c 'import importlib.util, sys; sys.exit(importlib.util.find_spec("vosk") is None)' 2>/dev/null
}

_voice_listening() {
  local f
  f="$(_voice_rt)/voice.lock"
  [[ -e "$f" ]] || return 1
  ! flock -n "$f" true 2>/dev/null
}

_voice_status() {
  local json="$1" en=false key model=false vosk=false listening=false
  _voice_enabled && en=true
  key="$(_voice_key)"
  _voice_model_ok && model=true
  _voice_vosk_ok && vosk=true
  _voice_listening && listening=true
  if ((json)); then
    bass_json enabled "$en" key:str "$key" model "$model" vosk "$vosk" listening "$listening"
    return 0
  fi
  if [[ "$en" == true ]]; then
    echo "Voice control: on ($key)"
  else
    echo "Voice control: off"
  fi
  echo "Voice model: $([[ "$model" == true ]] && echo installed || echo "missing (package bass-voice-model)")"
  echo "Vosk: $([[ "$vosk" == true ]] && echo installed || echo "missing (package python-vosk)")"
}

_voice_off() {
  local f
  f="$(_voice_override)"
  mkdir -p "${f%/*}" || bass_die 1 "cannot create ${f%/*}"
  cat >"$f" <<'EOF' || bass_die 1 "cannot write $f"
# Bass: voice control is off (bass voice off). `bass voice on` removes this
# file. kglobalacceld reads this copy instead of
# /usr/share/kglobalaccel/org.bass.voice.desktop and skips it (NoDisplay).
[Desktop Entry]
Type=Application
Name=Talk to Bass
Exec=bass voice listen
Icon=bass-voice
NoDisplay=true
X-KDE-Shortcuts=
EOF
  _voice_busctl /component/org_bass_voice_desktop org.kde.kglobalaccel.Component cleanUp
  echo "Voice control: off"
}

_voice_on() {
  if ! _voice_enabled; then
    rm -f "$(_voice_override)" || bass_die 1 "cannot remove $(_voice_override)"
  fi
  _voice_busctl /kglobalaccel org.kde.KGlobalAccel doRegister as 4 "$_VOICE_DESKTOP" "" "Talk to Bass" ""
  _voice_busctl /kglobalaccel org.kde.KGlobalAccel unregister ss "$_VOICE_DESKTOP" ""
  echo "Voice control: on ($(_voice_key))"
}

bass_voice_main() {
  local action="" json=0 a
  case "${1:-}" in
    open) shift; _voice_open_typed "$@"; return ;;
    games) python3 -I "$(_voice_lib bass_voice_targets.py)" --list | cut -f2,3; return ;;
    teach) shift; _voice_teach "$@"; return ;;
    teach-run) shift; _voice_teach_run "$@"; return ;;
    vacuum) shift; _voice_vacuum "$@"; return ;;
  esac
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    listen) _voice_listen ;;
    shutdown) _voice_shutdown ;;
    status) _voice_status "$json" ;;
    on) _voice_on ;;
    off) _voice_off ;;
    *)
      echo "Usage: bass voice listen | open <name> | games | teach [name | forget] | vacuum [setup | forget] | shutdown | status [--json] | on | off" >&2
      return 2
      ;;
  esac
}
