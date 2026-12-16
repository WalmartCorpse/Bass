#!/usr/bin/env bash
# bass obs setup [--force] | status [--json] - Bass OBS preset (spec: "OBS").
# shellcheck shell=bash
#
# The preset (bass-settings, /usr/share/bass/obs, also in /etc/skel for new
# users) is a profile "Bass" and a scene collection "Bass":
#   - Advanced output, NVENC texture encoders (RTX 4070): recording
#     obs_nvenc_hevc_tex at CQP 20 into .mkv, streaming obs_nvenc_h264_tex at
#     CBR 8000 kb/s. Almost no game FPS cost.
#   - Canvas and output 2560x1080 (the MAG301CR2), 60 fps, 48 kHz.
#   - Six recorded audio tracks, one per GoXLR channel (node names from
#     tests/stubs/fixtures/goxlr-mapping.txt): 1 Stream Mix (Line4 source, the
#     GoXLR's broadcast mix, also the streaming track), 2 Game (Line1),
#     3 Chat (Headphones), 4 Music (Line2), 5 System (Speaker), 6 Mic (Headset =
#     the GoXLR's hardware-processed Chat Mic).
#   - Instant replay: a 60 s replay buffer (RecRB). `bass obs replay
#     start|save|stop` talks to OBS over its built-in websocket on 127.0.0.1
#     (libexec/bass-obs-ws); setup turns that server on with a random
#     password, unless the user already configured it. The firewall blocks
#     it from the network anyway. Bind "bass obs replay save" to a key in
#     System Settings > Keyboard > Shortcuts > Add New > Command.
# setup copies it into ~/.config/obs-studio for users that existed before
# Bass 1.1. It never overwrites an existing Bass profile or scene collection
# unless --force is given, and never touches the user's other profiles.

_OBS_SRC="/usr/share/bass/obs"

# Bass event sounds (bass_sound_play; a missing sound.sh only means no sound).
# shellcheck source=packages/bass-cli/lib/sound.sh
. "${BASS_LIB:-/usr/lib/bass}/sound.sh" 2>/dev/null || bass_sound_play() { :; }

_obs_dir() {
  bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/obs-studio"
}

_obs_setup() {
  local force="$1" src dst p s kept=0
  src="$(bass_path "$_OBS_SRC")"
  [[ -f "$src/basic.ini" ]] || bass_die 3 "the Bass OBS preset is not installed ($_OBS_SRC)"
  # OBS writes its profile and scene collection back when it quits.
  if pgrep -u "$(id -u)" -x obs >/dev/null 2>&1; then
    bass_die 1 "OBS is running; quit OBS and try again"
  fi
  dst="$(_obs_dir)"
  p="$dst/basic/profiles/Bass"
  s="$dst/basic/scenes"
  if [[ -d "$p" && "$force" != 1 ]]; then
    kept=1
  else
    mkdir -p "$p" || bass_die 1 "cannot create $p"
    cp -- "$src/basic.ini" "$src/recordEncoder.json" "$src/streamEncoder.json" "$p/" ||
      bass_die 1 "could not copy the OBS profile"
  fi
  if [[ -f "$s/Bass.json" && "$force" != 1 ]]; then
    kept=1
  else
    { mkdir -p "$s" && cp -- "$src/Bass.json" "$s/Bass.json"; } ||
      bass_die 1 "could not copy the OBS scene collection"
  fi
  # A first OBS start: make Bass the active profile and skip the wizard.
  [[ -f "$dst/user.ini" ]] || cp -- "$src/user.ini" "$dst/user.ini"
  _obs_websocket_setup "$dst" || echo "bass obs: could not set up the websocket (instant replay save)" >&2
  if ((kept)); then
    echo "OBS: the Bass profile/scenes already exist and were kept (use --force to replace them)."
  else
    echo "OBS: Bass profile and scene collection installed. In OBS pick Profile > Bass and Scene Collection > Bass."
  fi
}

# _obs_websocket_setup <obs-config-dir>: local websocket for `bass obs replay`.
# Never replaces a websocket config the user (or OBS) already has.
_obs_websocket_setup() {
  local f pw
  f="$1/plugin_config/obs-websocket/config.json"
  [[ -f "$f" ]] && return 0
  mkdir -p "${f%/*}" || return 1
  pw="$(head -c 18 /dev/urandom | base64 | tr -d '/+=' | head -c 20)"
  [[ -n "$pw" ]] || return 1
  (umask 077 && jq -n --arg p "$pw" '{alerts_enabled: false, auth_required: true, first_load: false,
    server_enabled: true, server_password: $p, server_port: 4455}' >"$f")
}

_obs_ws() { "${BASS_OBS_WS:-/usr/lib/bass/bass-obs-ws}" "$@"; }

_obs_replay() {
  local rc=0
  case "${1:-}" in
    save)
      _obs_ws SaveReplayBuffer >/dev/null || rc=$?
      case $rc in
        0)
          bass_sound_play bass-replay-saved
          echo "Replay saved (last 60 s), in OBS's recording folder."
          ;;
        1) bass_die 1 "OBS did not save: start the replay buffer first (bass obs replay start)" ;;
        *) bass_die 3 "OBS is not running (or its websocket is off: bass obs setup)" ;;
      esac
      ;;
    start | stop)
      if [[ "$1" == start ]]; then _obs_ws StartReplayBuffer >/dev/null || rc=$?; else _obs_ws StopReplayBuffer >/dev/null || rc=$?; fi
      ((rc == 0)) || bass_die "$((rc == 1 ? 1 : 3))" "OBS could not $1 the replay buffer"
      echo "Replay buffer: $1ed"
      ;;
    *) echo "Usage: bass obs replay start|save|stop" >&2; return 2 ;;
  esac
}

_obs_status() {
  local json="$1" installed=false profile=false
  command -v obs >/dev/null 2>&1 && installed=true
  [[ -f "$(_obs_dir)/basic/profiles/Bass/basic.ini" ]] && profile=true
  if ((json)); then
    bass_json installed "$installed" profile "$profile"
  else
    echo "OBS installed: $installed"
    echo "Bass profile: $profile"
  fi
}

bass_obs_main() {
  local action="" json=0 force=0 a rest=""
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      --force) force=1 ;;
      *) if [[ -z "$action" ]]; then action="$a"; elif [[ -z "$rest" ]]; then rest="$a"; fi ;;
    esac
  done
  case "$action" in
    setup) _obs_setup "$force" ;;
    status) _obs_status "$json" ;;
    replay) _obs_replay "${rest:-}" ;;
    *)
      echo "Usage: bass obs setup [--force] | status [--json] | replay start|save|stop" >&2
      return 2
      ;;
  esac
}
