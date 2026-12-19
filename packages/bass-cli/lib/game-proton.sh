#!/usr/bin/env bash
# Proton fallback (sourced by bin/bass-game; needs common.sh and game.sh).
# shellcheck shell=bash
#
# Steam's %command% is the tool chain: the Steam Linux Runtime, then
# `<proton tool>/proton waitforexitandrun`, then the game, and
# STEAM_COMPAT_TOOL_PATHS lists the tools innermost first. So Proton can be
# swapped for one launch without editing Steam's files or closing Steam:
# replace the argv element `<innermost>/proton` and the first entry of
# STEAM_COMPAT_TOOL_PATHS (bass_proton_swap; used for PROTON_RUN at launch
# and for the crash retry).
#
# A tool is a directory with an executable `proton`, a `toolmanifest.vdf` and
# a `version` file ("<unix-timestamp> <name>"). Tools are looked for in
# /usr/share/steam/compatibilitytools.d/*, <Steam root>/compatibilitytools.d/*
# and <library>/common/Proton*. A tool is GE when its version name starts
# with GE-Proton; every other tool counts as Valve's.
#
# Fallback after a crash on start: GE -> "Proton - Experimental", Valve -> the
# newest GE; only a tool that is not older (version timestamp >= the failed
# tool's, so the game's prefix is never downgraded) and needs the same
# runtime (require_tool_appid equal). PROTON_RUN (in Bass's .auto file) holds
# the chosen tool's directory name.

# bass_proton_innermost: print the innermost tool (first entry of
# STEAM_COMPAT_TOOL_PATHS, no trailing slash). 1 if there is none.
bass_proton_innermost() {
  local t="${STEAM_COMPAT_TOOL_PATHS:-}"
  t="${t%%:*}"
  while [[ "$t" == */ && "$t" != / ]]; do t="${t%/}"; done
  [[ -n "$t" ]] || return 1
  printf '%s\n' "$t"
}

# bass_proton_runtime <dir>: print the tool's require_tool_appid (from its
# toolmanifest.vdf; empty when it names none). 1 without a manifest.
bass_proton_runtime() {
  local line
  [[ -f "$1/toolmanifest.vdf" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^[[:space:]]*\"require_tool_appid\"[[:space:]]+\"([0-9]*)\" ]]; then
      printf '%s\n' "${BASH_REMATCH[1]}"
      return 0
    fi
  done <"$1/toolmanifest.vdf"
  echo
}

# _proton_info <dir>: print "<timestamp>\t<name>\t<require_tool_appid>" for a
# tool directory. 1 if it is not a tool (or its version file is unreadable).
_proton_info() {
  local d="$1" ts="" name="" app
  [[ -x "$d/proton" && -f "$d/toolmanifest.vdf" && -f "$d/version" ]] || return 1
  read -r ts name <"$d/version" 2>/dev/null
  [[ "$ts" =~ ^[0-9]{1,12}$ && -n "$name" ]] || return 1
  app="$(bass_proton_runtime "$d")" || return 1
  printf '%s\t%s\t%s\n' "$ts" "$name" "$app"
}

# bass_proton_timestamp <dir>: print the tool's version timestamp. 1 if it
# is not a readable tool.
bass_proton_timestamp() {
  local info
  info="$(_proton_info "$1")" || return 1
  printf '%s\n' "${info%%$'\t'*}"
}

# bass_proton_tools: print every installed tool, one per line:
# <dir>\t<timestamp>\t<name>\t<require_tool_appid>. Directories are real
# paths as found (with BASS_ROOT).
bass_proton_tools() {
  local root lib d info ng
  local -a dirs=()
  ng="$(shopt -p nullglob)"
  shopt -s nullglob
  dirs+=("$(bass_path /usr/share/steam/compatibilitytools.d)"/*)
  if root="$(_game_steam_root)"; then
    dirs+=("$(bass_path "$root")/compatibilitytools.d"/*)
  fi
  while IFS= read -r lib; do
    dirs+=("$lib/common"/Proton*)
  done < <(_game_libraries)
  eval "$ng"
  for d in "${dirs[@]}"; do
    info="$(_proton_info "$d")" || continue
    printf '%s\t%s\n' "$d" "$info"
  done
}

# _proton_is_ge <name>: the version name is a GE build.
_proton_is_ge() { [[ "$1" == GE-Proton* ]]; }

# bass_proton_same <a> <b>: the two paths are the same directory.
bass_proton_same() {
  [[ "$1" == "$2" ]] && return 0
  local a b
  a="$(readlink -f -- "$1" 2>/dev/null)" && b="$(readlink -f -- "$2" 2>/dev/null)" && [[ -n "$a" && "$a" == "$b" ]]
}

# bass_proton_fallback_for <dir>: print the tool to retry with after <dir>
# crashed, or exit 1 if there is none (see the top of this file).
bass_proton_fallback_for() {
  local failed="$1" info fts fname fapp d ts name app best="" bts=-1
  info="$(_proton_info "$failed")" || return 1
  IFS=$'\t' read -r fts fname fapp <<<"$info"
  while IFS=$'\t' read -r d ts name app; do
    [[ -n "$d" ]] || continue
    bass_proton_same "$d" "$failed" && continue
    [[ "$app" == "$fapp" ]] || continue
    ((10#$ts >= 10#$fts)) || continue
    if _proton_is_ge "$fname"; then
      [[ "${d##*/}" == "Proton - Experimental" ]] || continue
    else
      _proton_is_ge "$name" || continue
    fi
    if ((10#$ts > bts)); then
      best="$d"
      bts=$((10#$ts))
    fi
  done < <(bass_proton_tools)
  [[ -n "$best" ]] || return 1
  printf '%s\n' "$best"
}

# bass_proton_label <dir>: the tool's name for the owner: "Proton-GE" for GE,
# else the directory name with " - " as one space ("Proton Experimental").
bass_proton_label() {
  local info name b
  if info="$(_proton_info "$1")"; then
    IFS=$'\t' read -r _ name _ <<<"$info"
    _proton_is_ge "$name" && { echo Proton-GE; return 0; }
  fi
  b="${1%/}"
  b="${b##*/}"
  printf '%s\n' "${b// - / }"
}

# bass_proton_find <name>: print the installed tool whose directory name is
# <name> (the newest, if there are several). 1 if none.
bass_proton_find() {
  local d ts best="" bts=-1
  [[ -n "$1" ]] || return 1
  while IFS=$'\t' read -r d ts _; do
    [[ -n "$d" && "${d##*/}" == "$1" ]] || continue
    if ((10#$ts > bts)); then
      best="$d"
      bts=$((10#$ts))
    fi
  done < <(bass_proton_tools)
  [[ -n "$best" ]] || return 1
  printf '%s\n' "$best"
}

# bass_proton_run_label <name>: the label for a PROTON_RUN value (the Games
# page's Proton line): the installed tool's label, else the name with " - "
# as one space.
bass_proton_run_label() {
  local d
  if d="$(bass_proton_find "$1")"; then
    bass_proton_label "$d"
  else
    printf '%s\n' "${1// - / }"
  fi
}

# bass_proton_in_use: 0 when the game command (the caller's `cmd` array)
# runs through Proton: it holds the element <innermost tool>/proton.
bass_proton_in_use() {
  local inner a
  inner="$(bass_proton_innermost)" || return 1
  for a in "${cmd[@]}"; do
    [[ "$a" == "$inner/proton" ]] && return 0
  done
  return 1
}

# bass_proton_swap <newdir>: in the caller's `cmd` array, replace the element
# <innermost>/proton with <newdir>/proton, and make <newdir> the first entry
# of STEAM_COMPAT_TOOL_PATHS (exported). 1, with nothing changed, if the
# command holds no such element (a native game) or <newdir> is not a tool.
bass_proton_swap() {
  local new="${1%/}" inner rest i hit=0
  [[ -x "$new/proton" ]] || return 1
  inner="$(bass_proton_innermost)" || return 1
  for i in "${!cmd[@]}"; do
    [[ "${cmd[i]}" == "$inner/proton" ]] && hit=1
  done
  ((hit)) || return 1
  for i in "${!cmd[@]}"; do
    [[ "${cmd[i]}" == "$inner/proton" ]] && cmd[i]="$new/proton"
  done
  rest=""
  [[ "$STEAM_COMPAT_TOOL_PATHS" == *:* ]] && rest=":${STEAM_COMPAT_TOOL_PATHS#*:}"
  export STEAM_COMPAT_TOOL_PATHS="$new$rest"
}

# bass_proton_window: the crash-on-start window in seconds (BASS_PF_WINDOW,
# default 30).
bass_proton_window() {
  local w="${BASS_PF_WINDOW:-30}"
  [[ "$w" =~ ^[0-9]{1,4}$ ]] || w=30
  printf '%s\n' "$((10#$w))"
}

# bass_proton_crashed <rc> <seconds run> <stopping>: 0 when the run counts as
# a crash on start: non-zero, within the window, not stopped by Steam or the
# owner (stopping=1: bass-game got TERM/INT/HUP) and not ended by a signal
# that means "stop" (130 INT, 137 KILL, 143 TERM; Steam's Stop button).
bass_proton_crashed() {
  local rc="$1" secs="$2" stopping="$3"
  [[ "$rc" =~ ^[0-9]+$ && "$secs" =~ ^[0-9]+$ ]] || return 1
  ((rc != 0)) || return 1
  [[ "$stopping" == 0 ]] || return 1
  case "$rc" in 130 | 137 | 143) return 1 ;; esac
  ((secs < $(bass_proton_window)))
}

# bass_proton_fallback_on: PROTON_FALLBACK in bass.conf (on|off, default on).
bass_proton_fallback_on() { [[ "$(bass_conf_choice PROTON_FALLBACK on on off)" == on ]]; }

# bass_proton_notify <text>: tell the owner, in the background (the game
# never waits for it), without Steam's libraries.
bass_proton_notify() {
  (env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 10 notify-send --app-name=Bass --icon=bass-game \
    Bass "$1" </dev/null >/dev/null 2>&1 3>&- &)
}
