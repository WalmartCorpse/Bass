#!/usr/bin/env bash
# bass sound status|boot|play-boot|set|reset - boot sound and Bass sound theme.
# shellcheck shell=bash
#
#  Theme: /usr/share/sounds/Bass (bass-branding, freedesktop sound theme,
#  Inherits=ocean,freedesktop), made active for everyone by /etc/xdg/kdeglobals
#  [Sounds] Theme=Bass. All sounds are original (scripts/make-sounds.py).
#
#  Boot sound: /etc/xdg/autostart/bass-boot-sound.desktop runs
#  `bass sound play-boot` at login. It plays desktop-login once per boot: the
#  kernel's boot_id is stored in ~/.local/state/bass/boot-sound, so logging out
#  and in again (or unlocking) stays silent. BOOT_SOUND=off in bass.conf
#  silences it. It plays through PipeWire (pw-play) as a normal stream, so it
#  follows the system volume. Nothing keeps running afterwards.
#
#  Swapping sounds: `bass sound set <event> <file>` copies the file into the
#  user theme ~/.local/share/sounds/Bass-custom (Inherits=Bass, so every sound
#  not swapped stays Bass) and makes Bass-custom the KDE sound theme.
#  `bass sound reset [<event>]` undoes it; with no custom sound left the user
#  setting is removed and the system default (Bass) applies again.

BASS_SOUND_EVENTS=(desktop-login desktop-logout dialog-information dialog-warning
  dialog-error message-new-instant message-attention device-added device-removed
  audio-volume-change camera-shutter completion-success bell theme-demo)

_SOUND_SYS="/usr/share/sounds/Bass/stereo"

_sound_custom() {
  bass_path "${XDG_DATA_HOME:-$HOME/.local/share}/sounds/Bass-custom"
}

_sound_note() { echo "bass sound: $*" >&2; }

_sound_is_event() {
  local e
  for e in "${BASS_SOUND_EVENTS[@]}"; do
    [[ "$e" == "$1" ]] && return 0
  done
  return 1
}

# _sound_custom_events: print events that have a custom file.
_sound_custom_events() {
  local f
  for f in "$(_sound_custom)"/stereo/*; do
    [[ -f "$f" ]] || continue
    f="${f##*/}"
    printf '%s\n' "${f%.*}"
  done | sort -u
}

# _sound_file <event>: the file that plays for <event> (custom first).
_sound_file() {
  local f
  for f in "$(_sound_custom)/stereo/$1".*; do
    [[ -f "$f" ]] && { printf '%s\n' "$f"; return 0; }
  done
  f="$(bass_path "$_SOUND_SYS/$1.oga")"
  [[ -f "$f" ]] && { printf '%s\n' "$f"; return 0; }
  return 1
}

_sound_boot_on() {
  [[ "$(bass_conf_get BOOT_SOUND | tail -n1)" != off ]]
}

_sound_theme() {
  local t=""
  command -v kreadconfig6 >/dev/null 2>&1 &&
    t="$(kreadconfig6 --file kdeglobals --group Sounds --key Theme 2>/dev/null)"
  printf '%s\n' "${t:-Bass}"
}

_sound_status() {
  local json="$1" theme boot=false custom
  theme="$(_sound_theme)"
  _sound_boot_on && boot=true
  custom="$(_sound_custom_events)"
  if ((json)); then
    printf '{"theme":%s,"boot_sound":%s,"custom":%s}\n' \
      "$(jq -Rn --arg t "$theme" '$t')" "$boot" \
      "$(printf '%s\n' "$custom" | jq -R -s -c 'split("\n") | map(select(length > 0))')"
  else
    echo "Sound theme: $theme"
    echo "Boot sound: $([[ "$boot" == true ]] && echo on || echo off)"
    [[ -n "$custom" ]] && echo "Your own sounds: ${custom//$'\n'/, }"
  fi
  return 0
}

_sound_play_boot() {
  local idf id marker f
  _sound_boot_on || return 0
  idf="$(bass_path /proc/sys/kernel/random/boot_id)"
  [[ -r "$idf" ]] && id="$(cat "$idf")"
  [[ -n "${id:-}" ]] || { _sound_note "no boot id, not playing"; return 0; }
  marker="$(bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/boot-sound")"
  [[ -f "$marker" && "$(cat "$marker")" == "$id" ]] && return 0
  mkdir -p "${marker%/*}" && printf '%s\n' "$id" >"$marker"
  f="$(_sound_file desktop-login)" || { _sound_note "boot sound file missing"; return 0; }
  command -v pw-play >/dev/null 2>&1 || { _sound_note "pw-play not found"; return 0; }
  pw-play "$f" || _sound_note "could not play the boot sound"
  return 0
}

# _sound_kind <file>: print the extension for a supported audio file, by magic.
# KDE plays theme sounds through libcanberra, which decodes Ogg Vorbis and WAV
# only; an Opus or FLAC file would make that event silent, so they are refused.
_sound_kind() {
  local a b
  a="$(head -c 4 -- "$1" 2>/dev/null | tr -d '\0')"
  b="$(tail -c +9 -- "$1" 2>/dev/null | head -c 4 | tr -d '\0')"
  case "$a" in
    OggS) head -c 64 -- "$1" | LC_ALL=C grep -qa 'vorbis' && echo oga || return 1 ;;
    RIFF) [[ "$b" == WAVE ]] && echo wav || return 1 ;;
    *) return 1 ;;
  esac
}

_sound_set() {
  local ev="$1" file="$2" kind dir
  _sound_is_event "$ev" || {
    echo "bass sound: unknown event '$ev'. Events: ${BASS_SOUND_EVENTS[*]}" >&2
    return 2
  }
  [[ -f "$file" ]] || { echo "bass sound: no such file: $file" >&2; return 2; }
  kind="$(_sound_kind "$file")" || {
    echo "bass sound: $file is not an Ogg Vorbis or WAV file (convert it, e.g. ffmpeg -i in.mp3 -c:a libvorbis out.ogg)" >&2
    return 2
  }
  dir="$(_sound_custom)"
  mkdir -p "$dir/stereo" || bass_die 1 "cannot create $dir"
  rm -f -- "$dir/stereo/$ev".*
  cp -- "$file" "$dir/stereo/$ev.$kind" || bass_die 1 "could not copy $file"
  cat >"$dir/index.theme" <<'EOF'
[Sound Theme]
Name=Bass (your sounds)
Comment=Your own sounds on top of the Bass theme (bass sound set/reset)
Inherits=Bass,ocean,freedesktop
Directories=stereo

[stereo]
OutputProfile=stereo
EOF
  if command -v kwriteconfig6 >/dev/null 2>&1; then
    kwriteconfig6 --file kdeglobals --group Sounds --key Theme Bass-custom
  fi
  echo "Sound for $ev: $file"
}

_sound_reset() {
  local ev="${1:-}" dir
  dir="$(_sound_custom)"
  if [[ -n "$ev" ]]; then
    _sound_is_event "$ev" || { echo "bass sound: unknown event '$ev'" >&2; return 2; }
    rm -f -- "$dir/stereo/$ev".*
  else
    rm -rf -- "$dir/stereo"
  fi
  if [[ -z "$(_sound_custom_events)" ]]; then
    rm -rf -- "$dir"
    if command -v kwriteconfig6 >/dev/null 2>&1 && [[ "$(_sound_theme)" == Bass-custom ]]; then
      kwriteconfig6 --file kdeglobals --group Sounds --key Theme --delete
    fi
  fi
  echo "Sounds reset${ev:+ for $ev}"
}

bass_sound_main() {
  local json=0 a
  local -a args=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    status) _sound_status "$json" ;;
    boot)
      case "${args[1]:-}" in
        on | off)
          bass_conf_set BOOT_SOUND "${args[1]}" || bass_die 1 "could not save the setting"
          echo "Boot sound: ${args[1]}"
          ;;
        *) echo "Usage: bass sound boot on|off" >&2; return 2 ;;
      esac
      ;;
    play-boot) _sound_play_boot ;;
    set) _sound_set "${args[1]:-}" "${args[2]:-}" ;;
    reset) _sound_reset "${args[1]:-}" ;;
    *)
      echo "Usage: bass sound status [--json] | boot on|off | play-boot | set <event> <file> | reset [<event>]" >&2
      return 2
      ;;
  esac
}
