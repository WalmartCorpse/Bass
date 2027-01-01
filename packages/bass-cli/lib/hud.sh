#!/usr/bin/env bash
# bass hud on|off|status [--json] | discord on|off - the second-monitor HUD.
# shellcheck shell=bash
#
# While a game that starts through Bass runs and a second monitor is
# connected, a strip on that monitor shows FPS, 1% low, temperatures and ping,
# with Discord below it (bass_cc.hud, hud_layout.js). Nothing runs otherwise.
# bass.conf: HUD=on|off (default on), HUD_DISCORD=on|off (default on).
#
# bass-game's side (sourced by bin/bass-game):
#   bass_hud_wanted      HUD on, two monitors, not a VR session
#   bass_hud_log_opts    MangoHud options for a log only the HUD reads, when
#                        the play is not logged already (bench, stutter): one
#                        sample every 20 ms, which also keeps MangoHud's own
#                        copy of the log small over a long evening
#   bass_helper_hud      the helper unit's body (bass_run_helper hud)
#   _hud_teardown        removes that log
# Run record: HUD_LOG (the folder to follow), HUD_SAMPLED, HUD_SINCE.

declare -p BASS_TEARDOWN_HOOKS >/dev/null 2>&1 || BASS_TEARDOWN_HOOKS=()
[[ " ${BASS_TEARDOWN_HOOKS[*]} " == *" _hud_teardown "* ]] || BASS_TEARDOWN_HOOKS+=(_hud_teardown)

_hud_conf() { bass_conf_choice "$1" on on off; }

# _hud_screens: how many monitors are connected (the kernel's own list: no
# program is started for it, so it costs a game start nothing).
_hud_screens() {
  local f n=0
  for f in "$(bass_path /sys/class/drm)"/card*-*/status; do
    [[ "$(cat "$f" 2>/dev/null)" == connected ]] && n=$((n + 1))
  done
  echo "$n"
}

bass_hud_wanted() {
  [[ "$(_hud_conf HUD)" == on ]] && (($(_hud_screens) >= 2))
}

_hud_logbase() { printf '%s/bass/hud\n' "${XDG_CACHE_HOME:-$HOME/.cache}"; }

# bass_hud_log_opts <pid>: make this play's log folder, print the options.
bass_hud_log_opts() {
  local out
  out="$(_hud_logbase)/$1"
  [[ "$out" != *,* ]] || return 1 # a comma would split MangoHud's option list
  mkdir -p "$(bass_path "$out")" 2>/dev/null || return 1
  printf 'autostart_log=1,log_interval=20,output_folder=%s\n' "$out"
}

# bass_helper_hud <pid>: become the HUD. One HUD at a time: a second game's
# waits for nothing and just does not open another.
bass_helper_hud() {
  local pid="$1" log since id name="" fd
  local -a args=(--pid "$pid")
  exec {fd}>"$(bass_run_dir)/hud.lock" || return 1
  flock -n "$fd" || return 0
  log="$(bass_run_get "$pid" HUD_LOG)"
  since="$(bass_run_get "$pid" HUD_SINCE)"
  [[ -z "$log" ]] || args+=(--log "$log" --since "${since:-0}")
  [[ "$(bass_run_get "$pid" HUD_SAMPLED)" != 1 ]] || args+=(--sampled)
  id="$(bass_run_get "$pid" APPID)"
  if _game_valid_id "$id" && ((10#$id > 0)); then
    name="$(_game_name "$((10#$id))")"
    [[ -z "$name" ]] || args+=("--name=$name")
  fi
  [[ "$(_hud_conf HUD_DISCORD)" == off ]] || args+=(--discord)
  exec "${BASS_HUD:-/usr/bin/bass-hud}" "${args[@]}"
}

# _hud_teardown <pid>: the play's log goes; also logs of games that are long
# gone (a power cut).
_hud_teardown() {
  local d f
  d="$(bass_path "$(_hud_logbase)")"
  [[ "$1" =~ ^[0-9]+$ ]] && rm -rf "${d:?}/$1"
  for f in "$d"/*; do
    [[ "${f##*/}" =~ ^[0-9]+$ ]] && ! kill -0 "${f##*/}" 2>/dev/null && rm -rf "$f"
  done
  return 0
}

bass_hud_main() {
  local json=0 a on dc n text
  local -a args=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    on | off)
      bass_conf_set HUD "${args[0]}" || bass_die 1 "could not save the setting"
      echo "Second-monitor HUD: ${args[0]}"
      ;;
    discord)
      [[ "${args[1]:-}" == on || "${args[1]:-}" == off ]] || { echo "Usage: bass hud discord on|off" >&2; return 2; }
      bass_conf_set HUD_DISCORD "${args[1]}" || bass_die 1 "could not save the setting"
      echo "Discord under the HUD: ${args[1]}"
      ;;
    status)
      on="$(_hud_conf HUD)" dc="$(_hud_conf HUD_DISCORD)" n="$(_hud_screens)"
      if [[ "$on" == off ]]; then text="Second-monitor HUD: off"
      elif ((n < 2)); then text="Second-monitor HUD: on, but only one monitor is connected"
      else text="Second-monitor HUD: on while a game runs$([[ "$dc" == on ]] && echo ", with Discord below it")"
      fi
      if ((json)); then
        bass_json hud "$([[ "$on" == on ]] && echo true || echo false)" \
          discord "$([[ "$dc" == on ]] && echo true || echo false)" screens "$n" text "$text"
      else
        echo "$text"
      fi
      ;;
    *)
      echo "Usage: bass hud on|off | discord on|off | status [--json]" >&2
      return 2
      ;;
  esac
}
