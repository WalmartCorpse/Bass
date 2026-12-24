#!/usr/bin/env bash
# bass speed status [--json] - the Speed page's "While you play" lines (1.4).
# shellcheck shell=bash
#
# Read-only: it only reads what the 1.4 pieces left behind and never changes
# anything (no pkexec, no bass-root, no unit started or stopped, no daemon).
# The three checks that call something outside bash (tearing: drm_info; fans:
# systemctl; shader: du) run at the same time, each in its own bash under
# `timeout` (BASS_SPEED_WAIT seconds, default 5; tests set it lower), so the
# whole command takes at most about one BASS_SPEED_WAIT. Everything else only
# reads files.
#
#  status --json  {"items":[{"id","on","text"}...],"tearing_supported":
#                  "yes|no|unknown","shader_bytes":N,"shader_note":bool}
#                 ids in this order, each with on = green dot, else grey:
#    sched       on while you play: sched_ext disabled now (or running
#                Bass's own, /run/bass/sched) and scx_lavd installed.
#                Another scheduler running without Bass's record: grey,
#                Bass leaves it alone (as bass-root sched-on does).
#                No sched_ext or no scx_lavd: not available.
#    gpu_lock    always on (the GPU lock is per game; Games page)
#    tearing     bass_tearing_supported (lib/game-tearing.sh); unknown (also
#                a check that does not answer in time) acts like yes, as
#                bass-game does
#    background  always on (Boost pauses the timers)
#    ping        the text is net.sh's _net_shape_text, the one owner of the
#                ping stabiliser sentence (never built here); on when the
#                sentence says "on while you play" or "on now"
#    fans        _fan_game_state / _fan_game_text (lib/fan.sh); on when ready.
#                A fan check that does not answer in time says so (off).
#    shader      bass_shader_cache_bytes (lib/clean.sh), the total of all
#                shader caches. At or below NVIDIA's per-cache limit
#                (__GL_SHADER_DISK_CACHE_SIZE, Bass's 12 GiB by default):
#                "X of 12 GB"; above it: "X (NVIDIA's own limit is 12 GB per
#                cache)". shader_note when the total is above 20 GiB (the
#                point where bass clean offers shaderall). A size that is not
#                known in time: shader_bytes 0, on false, "size not known
#                right now".
#  status         the same texts, one line each.

# shellcheck source=packages/bass-cli/lib/net.sh
. "${BASS_LIB:-/usr/lib/bass}/net.sh" || return 1
# shellcheck source=packages/bass-cli/lib/fan.sh
. "${BASS_LIB:-/usr/lib/bass}/fan.sh" || return 1

_SPEED_NV_CACHE_DEFAULT=12884901888 # 12 GiB, as bin/bass-game and 60-bass-gaming.conf
_SPEED_SHADER_NOTE=21474836480      # 20 GiB, clean.sh's _CLEAN_SHADER_LIMIT

# _speed_wait: the timeout in seconds for one outside check.
_speed_wait() {
  local w="${BASS_SPEED_WAIT:-5}"
  [[ "$w" =~ ^[1-9][0-9]?$ ]] || w=5
  echo "$w"
}

# _speed_ask <lib.sh> <function> [args...]: run a function of another Bass
# library in its own bash under a timeout (its whole process group is killed
# when time is up), so a stuck drm_info, systemctl or du can never hang the
# page.
_speed_ask() {
  local lib="$1"
  shift
  # shellcheck disable=SC2016 # the inner bash expands them
  timeout "$(_speed_wait)" bash -c '. "$1/common.sh" && . "$1/$2" && shift 2 && "$@"' \
    _ "${BASS_LIB:-/usr/lib/bass}" "$lib" "$@" </dev/null 2>/dev/null
}

# _speed_fan: _fan_game_state under the timeout; "timeout" if it did not answer.
_speed_fan() {
  local out rc=0
  out="$(_speed_ask fan.sh _fan_game_state)" || rc=$?
  ((rc != 124)) || out="timeout"
  printf '%s\n' "$out"
}

# _speed_outside: set sup, fan and bytes from the three outside checks, run
# at the same time (each bounded by _speed_ask). Unchecked values stay empty.
_speed_outside() {
  local t
  sup="" fan="" bytes=""
  if t="$(mktemp -d 2>/dev/null)"; then
    _speed_ask game-tearing.sh bass_tearing_supported >"$t/tear" &
    _speed_fan >"$t/fan" &
    _speed_ask clean.sh bass_shader_cache_bytes >"$t/shader" &
    wait
    sup="$(cat "$t/tear" 2>/dev/null)"
    fan="$(cat "$t/fan" 2>/dev/null)"
    bytes="$(cat "$t/shader" 2>/dev/null)"
    rm -rf "$t"
  else
    sup="$(_speed_ask game-tearing.sh bass_tearing_supported)"
    fan="$(_speed_fan)"
    bytes="$(_speed_ask clean.sh bass_shader_cache_bytes)"
  fi
  return 0
}

# _speed_size <bytes>: "3.2 GB" from 1 GiB up (".0" left out), else "300 MB".
_speed_size() {
  awk -v b="$1" 'BEGIN {
    if (b >= 1073741824) { s = sprintf("%.1f", b / 1073741824); sub(/\.0$/, "", s); print s " GB" }
    else printf "%d MB\n", b / 1048576 }'
}

# _speed_sched: "<on>\t<text>" for the gaming scheduler.
_speed_sched() {
  local sx state=""
  sx="$(bass_path /sys/kernel/sched_ext)"
  if [[ ! -r "$sx/state" ]]; then
    printf 'false\tGaming scheduler: not available on this kernel\n'
    return 0
  fi
  IFS= read -r state <"$sx/state" || true
  if [[ "$state" != disabled && ! -e "$(bass_path /run/bass/sched)" ]]; then
    printf 'false\tGaming scheduler: another scheduler is running; Bass leaves it alone\n'
  elif [[ ! -x "$(bass_path /usr/bin/scx_lavd)" ]]; then
    printf 'false\tGaming scheduler: not available on this kernel\n'
  else
    printf 'true\tGaming scheduler: on while you play\n'
  fi
}

# _speed_items: print "<id>\t<on>\t<text>" per item, then "tearing\t<v>" and
# "shader\t<bytes>\t<note>" lines prefixed with "=".
_speed_items() {
  local on text sup fan bytes limit note=false
  _speed_outside

  printf 'sched\t%s\n' "$(_speed_sched)"

  printf 'gpu_lock\ttrue\tSteady GPU clocks: on while you play competitive games\n'

  [[ "$sup" == yes || "$sup" == no ]] || sup=unknown
  if [[ "$sup" == no ]]; then
    printf "tearing\tfalse\tTearing isn't supported by the graphics driver yet\n"
  else
    printf 'tearing\ttrue\tTearing allowed: competitive games (lowest latency)\n'
  fi

  printf 'background\ttrue\tBackground tasks: paused while you play\n'

  text="$(_net_shape_text)"
  on=false
  [[ "$text" =~ ^[^:]*:\ on( |$) ]] && on=true
  printf 'ping\t%s\t%s\n' "$on" "$text"

  fan="${fan%% *}"
  [[ "$fan" =~ ^(ready|coolercontrol|off|failed|timeout)$ ]] || fan=failed
  on=false
  [[ "$fan" == ready ]] && on=true
  printf 'fans\t%s\t%s\n' "$on" "$(_fan_game_text "$fan")"

  limit="${__GL_SHADER_DISK_CACHE_SIZE:-}"
  [[ "$limit" =~ ^[1-9][0-9]{0,17}$ ]] || limit=$_SPEED_NV_CACHE_DEFAULT
  if [[ "$bytes" =~ ^[0-9]{1,18}$ ]]; then
    ((bytes > _SPEED_SHADER_NOTE)) && note=true
    if ((bytes > limit)); then
      printf "shader\ttrue\tShader cache: %s (NVIDIA's own limit is %s per cache)\n" "$(_speed_size "$bytes")" "$(_speed_size "$limit")"
    else
      printf 'shader\ttrue\tShader cache: %s of %s\n' "$(_speed_size "$bytes")" "$(_speed_size "$limit")"
    fi
  else
    bytes=0
    printf 'shader\tfalse\tShader cache: size not known right now\n'
  fi

  printf '=tearing\t%s\n=shader\t%s\t%s\n' "$sup" "$bytes" "$note"
}

_speed_status() {
  local json="$1" id on text sup=unknown bytes=0 note=false items="" rows
  rows="$(_speed_items)"
  while IFS=$'\t' read -r id on text; do
    case "$id" in
      =tearing) sup="$on" ;;
      =shader) bytes="$on" note="$text" ;;
      *)
        if ((json)); then
          [[ -n "$items" ]] && items+=","
          items+="{\"id\":$(_bass_json_str "$id"),\"on\":$on,\"text\":$(_bass_json_str "$text")}"
        else
          printf '%s\n' "$text"
        fi
        ;;
    esac
  done <<<"$rows"
  if ((json)); then
    printf '{"items":[%s],"tearing_supported":%s,"shader_bytes":%s,"shader_note":%s}\n' \
      "$items" "$(_bass_json_str "$sup")" "$bytes" "$note"
  fi
}

bass_speed_main() {
  local action="" json=0 a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      -*) action=bad ;;
      *)
        if [[ -z "$action" ]]; then action="$a"; else action=bad; fi
        ;;
    esac
  done
  case "$action" in
    status) _speed_status "$json" ;;
    *)
      echo "Usage: bass speed status [--json]" >&2
      return 2
      ;;
  esac
}
