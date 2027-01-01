#!/usr/bin/env bash
# Less sound delay while a game runs (sourced by bin/bass-game and audio.sh).
# The work and the reasons: libexec/bass-audio-delay.
# shellcheck shell=bash
#
# bass.conf AUDIO_DELAY=low|normal (default low). A game on the competitive
# list starts at 128 frames, every other at 256. A game where that crackled
# starts at the size that held: ~/.local/state/bass/games/<appid>.audio (128,
# 256, 512, or 0 = leave it alone). `bass game reset` forgets it.

_game_audiofile() { printf '%s/%s.audio\n' "$(_game_statedir)" "$1"; }

bass_audio_delay_on() { [[ "$(bass_conf_choice AUDIO_DELAY low low normal)" == low ]]; }

# bass_helper_audiodelay <pid>: the helper unit's body (bass_run_helper).
bass_helper_audiodelay() {
  local pid="$1" id start=256 best f=""
  local -a args=()
  bass_audio_delay_on || return 0
  id="$(bass_run_get "$pid" APPID)"
  if _game_valid_id "$id" && ((10#$id > 0)); then
    id=$((10#$id))
    bass_game_is_competitive "$id" && start=128
    f="$(_game_audiofile "$id")"
    best="$(head -n1 "$f" 2>/dev/null)"
    case "$best" in
      0) return 0 ;;
      128 | 256 | 512) ((best > start)) && start="$best" ;;
    esac
    mkdir -p "${f%/*}" 2>/dev/null && args=(--best-file "$f")
  fi
  exec python3 -I "${BASS_AUDIO_DELAY:-/usr/lib/bass/bass-audio-delay}" --pid "$pid" --start "$start" "${args[@]}"
}
