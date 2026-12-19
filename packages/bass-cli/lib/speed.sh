#!/usr/bin/env bash
# bass speed status [--json] - the Speed page's "While you play" lines (1.4).
# shellcheck shell=bash
#
# Read-only: it only reads what the 1.4 pieces left behind and never changes
# anything (no pkexec, no bass-root, no unit started or stopped, no daemon).
# Every check that calls something outside bash is bounded by a timeout
# (BASS_SPEED_WAIT seconds, default 5; tests set it lower).
#
#  status --json  {"items":[{"id","on","text"}...],"tearing_supported":
#                  "yes|no|unknown","shader_bytes":N,"shader_note":bool}
#                 ids in this order, each with on = green dot, else grey:
#    sched       sched_ext in the kernel and scx_lavd installed (bass-root
#                sched-on's own conditions)
#    gpu_lock    always on (the GPU lock is per game; Games page)
#    tearing     bass_tearing_supported (lib/game-tearing.sh); unknown acts
#                like yes, as bass-game does
#    background  always on (Boost pauses the timers)
#    ping        the text is net.sh's _net_shape_text, the one owner of the
#                ping stabiliser sentence (never built here); on when the
#                sentence says "on while you play" or "on now"
#    fans        _fan_game_state / _fan_game_text (lib/fan.sh); on when ready.
#                A fan check that does not answer in time counts as failed.
#    shader      bass_shader_cache_bytes (lib/clean.sh) against NVIDIA's cache
#                size (__GL_SHADER_DISK_CACHE_SIZE, Bass's 12 GiB by default);
#                shader_note when the total is above 20 GiB (the point where
#                bass clean offers shaderall). A size that is not known in
#                time: shader_bytes 0, on false, "size not known right now".
#  status         the same texts, one line each.

# shellcheck source=packages/bass-cli/lib/net.sh
. "${BASS_LIB:-/usr/lib/bass}/net.sh" || return 1
# shellcheck source=packages/bass-cli/lib/game-tearing.sh
. "${BASS_LIB:-/usr/lib/bass}/game-tearing.sh" || return 1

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
# when time is up), so a stuck systemctl or du can never hang the page.
_speed_ask() {
  local lib="$1"
  shift
  # shellcheck disable=SC2016 # the inner bash expands them
  timeout "$(_speed_wait)" bash -c '. "$1/common.sh" && . "$1/$2" && shift 2 && "$@"' \
    _ "${BASS_LIB:-/usr/lib/bass}" "$lib" "$@" </dev/null 2>/dev/null
}

# _speed_size <bytes>: "3.2 GB" from 1 GiB up (".0" left out), else "300 MB".
_speed_size() {
  awk -v b="$1" 'BEGIN {
    if (b >= 1073741824) { s = sprintf("%.1f", b / 1073741824); sub(/\.0$/, "", s); print s " GB" }
    else printf "%d MB\n", b / 1048576 }'
}

# _speed_items: print "<id>\t<on>\t<text>" per item, then "tearing\t<v>" and
# "shader\t<bytes>\t<note>" lines prefixed with "=".
_speed_items() {
  local on text sup fan bytes limit note=false sx
  sx="$(bass_path /sys/kernel/sched_ext)"
  if [[ -r "$sx/state" && -x "$(bass_path /usr/bin/scx_lavd)" ]]; then
    printf 'sched\ttrue\tGaming scheduler: on while you play\n'
  else
    printf 'sched\tfalse\tGaming scheduler: not available on this kernel\n'
  fi

  printf 'gpu_lock\ttrue\tSteady GPU clocks: on while you play competitive games\n'

  sup="$(bass_tearing_supported)"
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

  fan="$(_speed_ask fan.sh _fan_game_state)" || fan=failed
  fan="${fan%% *}"
  [[ -n "$fan" ]] || fan=failed
  on=false
  [[ "$fan" == ready ]] && on=true
  printf 'fans\t%s\t%s\n' "$on" "$(_speed_ask fan.sh _fan_game_text "$fan" || echo "Fans: BIOS curve (fan check failed)")"

  limit="${__GL_SHADER_DISK_CACHE_SIZE:-}"
  [[ "$limit" =~ ^[1-9][0-9]{0,17}$ ]] || limit=$_SPEED_NV_CACHE_DEFAULT
  if bytes="$(_speed_ask clean.sh bass_shader_cache_bytes)" && [[ "$bytes" =~ ^[0-9]{1,18}$ ]]; then
    ((bytes > _SPEED_SHADER_NOTE)) && note=true
    printf 'shader\ttrue\tShader cache: %s of %s\n' "$(_speed_size "$bytes")" "$(_speed_size "$limit")"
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
