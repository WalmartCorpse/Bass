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
# setup copies it into ~/.config/obs-studio for users that existed before
# Bass 1.1. It never overwrites an existing Bass profile or scene collection
# unless --force is given, and never touches the user's other profiles.

_OBS_SRC="/usr/share/bass/obs"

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
  if ((kept)); then
    echo "OBS: the Bass profile/scenes already exist and were kept (use --force to replace them)."
  else
    echo "OBS: Bass profile and scene collection installed. In OBS pick Profile > Bass and Scene Collection > Bass."
  fi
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
  local action="" json=0 force=0 a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      --force) force=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    setup) _obs_setup "$force" ;;
    status) _obs_status "$json" ;;
    *)
      echo "Usage: bass obs setup [--force] | status [--json]" >&2
      return 2
      ;;
  esac
}
