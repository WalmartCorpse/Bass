#!/usr/bin/env bash
# Allow tearing per game (spec item 3): a KWin window rule only while the game
# runs. Sourced by bin/bass-game (rule, teardown hook, winclass helper) and by
# `bass boost restore-session` (stale rules after a crash or reboot).
# shellcheck shell=bash
#
# The rule: one group per running game, [bass-tearing-<appid>], in the owner's
# ~/.config/kwinrulesrc:
#   Description=Bass: allow tearing
#   wmclass=<class>  wmclassmatch=1 (exact)  tearing=true  tearingrule=2 (Force)
# Keys and values from kwin src/rulesettings.kcfg. KWin >= 6.8 reads every
# group as its own rule (cascaded window rules; bass-settings depends on
# kwin>=6.8 for /etc/xdg/kwinrulesrc already), so the owner's [General] list
# is never edited. After each change `qdbus6 org.kde.KWin /KWin reconfigure`
# makes KWin reload its rules. KWin's own [Compositing] AllowTearing default
# (true) is left alone.
#
# Editing the owner's file: always the whole file through a temp file and an
# atomic rename (never in place), under flock on
# $XDG_RUNTIME_DIR/bass/kwinrules.lock, so two games (or a killed earlier run
# of the teardown) cannot lose each other's edit. Only groups named exactly
# [bass-tearing-<digits>] are ever removed; every other line stays as it was.
#
# Window class: the learned WINCLASS (Bass-written key, <appid>.auto), else
# steam_app_<appid> for a Proton game (its command runs <tool>/proton). A
# native game without WINCLASS gets no rule this time; the winclass helper
# (60 s in) asks KWin for the class of the game's windows and stores it, so
# the rule applies from the next start.
#
# Capability: KWin can tear only when the driver reports async page flips for
# atomic commits (DRM_CAP_ATOMIC_ASYNC_PAGE_FLIP, a drmGetCap device cap).
# bass_tearing_supported reads it with `drm_info -j` when drm_info is installed
# (it is not in the Arch/CachyOS repos, so bass-meta cannot depend on it) and caches yes|no in $XDG_RUNTIME_DIR/bass/tearing-supported
# (once per boot: the runtime dir never outlives one).

# The teardown hook (lib/game-run.sh), added once even if sourced again.
declare -p BASS_TEARDOWN_HOOKS >/dev/null 2>&1 || BASS_TEARDOWN_HOOKS=()
[[ " ${BASS_TEARDOWN_HOOKS[*]} " == *" _tear_rule_teardown "* ]] || BASS_TEARDOWN_HOOKS+=(_tear_rule_teardown)

_tear_rt() { bass_path "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bass"; }
_tear_rules_file() { bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/kwinrulesrc"; }

# _tear_kwin <qdbus6 args...>: one call to KWin, without Steam's libraries,
# never hanging (5 s).
_tear_kwin() {
  env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 5 qdbus6 org.kde.KWin "$@" </dev/null 2>/dev/null
}

# The drm_info JSON key. ASSUMED, NOT CONFIRMED against the packaged
# drm_info source (gitlab.freedesktop.org/emersion/drm_info, json.c; the
# build environment could not reach it): `drm_info -j` prints one object per
# device node ("/dev/dri/cardN"), whose "driver" object holds "client_caps"
# (drmSetClientCap names, booleans) and "caps" (drmGetCap names without the
# DRM_CAP_ prefix, numbers, null when the query fails). DRM_CAP_ATOMIC_ASYNC_
# PAGE_FLIP is a drmGetCap cap, so the key is taken as
# .driver.caps.ATOMIC_ASYNC_PAGE_FLIP (with .driver.client_caps as a
# fallback). Release check D14 confirms it on the PC; if the key differs,
# the answer is "unknown", which acts like "yes" (rule still written).
# The card that drives the screen: devices with a connected connector
# (status 1 = DRM_MODE_CONNECTED); if none says so, every device. yes when one
# of them reports the cap, no when all of them report 0, else unknown.
# shellcheck disable=SC2016  # a jq program: $all is jq's
_TEAR_JQ='
  [ to_entries[] | .value | objects
    | { shown: ([.connectors[]? | objects | select(.status == 1)] | length > 0),
        cap: (try (.driver.caps.ATOMIC_ASYNC_PAGE_FLIP // .driver.client_caps.ATOMIC_ASYNC_PAGE_FLIP) catch null) } ]
  | . as $all
  | ([ .[] | select(.shown) ] | if length > 0 then . else $all end)
  | [ .[].cap | select(. != null) ]
  | if length == 0 then "unknown"
    elif any(.[]; . == true or (type == "number" and . > 0)) then "yes"
    else "no" end'

# bass_tearing_supported: print yes|no|unknown. yes and no are cached for the
# boot; unknown (no drm_info, it failed, or the key is not there) is asked
# again next time and acts like yes.
bass_tearing_supported() {
  local c v="" j
  c="$(_tear_rt)/tearing-supported"
  v="$(cat "$c" 2>/dev/null)"
  if [[ "$v" == yes || "$v" == no ]]; then
    printf '%s\n' "$v"
    return 0
  fi
  v=""
  if command -v drm_info >/dev/null 2>&1 &&
    j="$(env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 10 drm_info -j </dev/null 2>/dev/null)"; then
    v="$(jq -r "$_TEAR_JQ" <<<"$j" 2>/dev/null)"
  fi
  if [[ "$v" == yes || "$v" == no ]]; then
    mkdir -p "${c%/*}" 2>/dev/null && printf '%s\n' "$v" >"$c.$$" 2>/dev/null && mv -f "$c.$$" "$c" 2>/dev/null
    rm -f "$c.$$" 2>/dev/null
  else
    v=unknown
  fi
  printf '%s\n' "$v"
}

# bass_tearing_class <appid> <game command...>: after bass_game_load, print
# the window class for the rule: WINCLASS, else steam_app_<appid> for a
# Proton game. 1 if not known yet (a native game Bass has not learned).
bass_tearing_class() {
  local id="$1" a
  shift
  if [[ -n "${G_WINCLASS:-}" ]]; then
    printf '%s\n' "$G_WINCLASS"
    return 0
  fi
  for a in "$@"; do
    if [[ "$a" == */proton ]]; then
      printf 'steam_app_%s\n' "$id"
      return 0
    fi
  done
  return 1
}

# _tear_rules_rewrite add|remove|all [<appid> [<class>]]: under the lock, write
# the rules file anew without the group(s) (and, for add, with the game's
# group at the end), then rename it over the old one. 0 changed, 3 nothing to
# change, 1 failed (the file is then as it was).
_tear_rules_rewrite() {
  local mode="$1" id="${2:-}" class="${3:-}" f dir tmp last
  f="$(_tear_rules_file)"
  [[ -L "$f" ]] && f="$(readlink -f "$f")" # a dotfiles link: edit what it points to
  dir="${f%/*}"
  # temp files of an edit that was killed (nobody else edits: we hold the lock)
  rm -f "$dir"/.kwinrulesrc.bass.* 2>/dev/null
  if [[ ! -e "$f" ]]; then
    [[ "$mode" == add ]] || return 3
    mkdir -p "$dir" 2>/dev/null || return 1
  elif [[ ! -f "$f" || ! -r "$f" ]]; then
    return 1
  fi
  tmp="$(mktemp "$dir/.kwinrulesrc.bass.XXXXXX" 2>/dev/null)" || return 1
  # Drop the group(s): header to the next header. Blank lines just before a
  # dropped group go with it, and come back if another group follows, so an
  # add and a remove leave the file byte for byte as it was.
  if [[ -e "$f" ]] && ! awk -v mode="$mode" -v id="$id" '
    function ours(l) { return mode == "all" ? l ~ /^\[bass-tearing-[0-9]+\]$/ : l == "[bass-tearing-" id "]" }
    function blanks(n) { while (n-- > 0) print "" }
    /^\[/ {
      if (ours($0)) { if (!skip) { held = pend; pend = 0 } skip = 1; next }
      if (skip) { skip = 0; pend = held }
      blanks(pend); pend = 0; print; next
    }
    skip { next }
    /^[ \t]*$/ { pend++; next }
    { blanks(pend); pend = 0; print }
    END { if (!skip) blanks(pend) }' "$f" >"$tmp" 2>/dev/null; then
    rm -f "$tmp"
    return 1
  fi
  if [[ "$mode" == add ]]; then
    last="$(tail -n1 "$tmp" 2>/dev/null)"
    if ! {
      [[ -n "$last" ]] && echo # a blank line between the last group and ours
      printf '%s\n' "[bass-tearing-$id]" "Description=Bass: allow tearing" "wmclass=$class" \
        "wmclassmatch=1" "tearing=true" "tearingrule=2"
    } >>"$tmp" 2>/dev/null; then
      rm -f "$tmp"
      return 1
    fi
  fi
  if [[ -e "$f" ]] && cmp -s "$tmp" "$f"; then
    rm -f "$tmp"
    return 3
  fi
  [[ -e "$f" ]] && chmod --reference="$f" "$tmp" 2>/dev/null
  if ! mv -fT "$tmp" "$f" 2>/dev/null; then
    rm -f "$tmp"
    return 1
  fi
  return 0
}

# _tear_locked <command...>: run it holding the kwinrulesrc lock (waits up to
# 30 s for another edit; 1 if the lock cannot be had).
_tear_locked() {
  local rt fd rc
  rt="$(_tear_rt)"
  mkdir -p "$rt" 2>/dev/null || return 1
  { exec {fd}>>"$rt/kwinrules.lock"; } 2>/dev/null || return 1
  if ! flock -w 30 "$fd" 2>/dev/null; then
    exec {fd}>&-
    return 1
  fi
  "$@"
  rc=$?
  exec {fd}>&-
  return "$rc"
}

# _tear_rule_add <appid> <class>: write the game's group (replacing an older
# one of the same game) and tell KWin. 2 on a bad app id or class; 1 if the
# file could not be written or KWin could not be told.
_tear_rule_add() {
  local rc=0
  [[ "$1" =~ ^[0-9]{1,10}$ && "${2:-}" =~ ^[A-Za-z0-9._-]{1,128}$ ]] || return 2
  _tear_locked _tear_rules_rewrite add "$1" "$2" || rc=$?
  ((rc == 0 || rc == 3)) || return 1
  _tear_kwin /KWin reconfigure >/dev/null || return 1
}

# _tear_rule_remove <appid>: remove the game's group, then tell KWin. 0 when
# it is gone (or never was; KWin is told only after a change).
_tear_rule_remove() {
  local rc=0
  [[ "$1" =~ ^[0-9]{1,10}$ ]] || return 2
  _tear_locked _tear_rules_rewrite remove "$1" || rc=$?
  ((rc == 3)) && return 0
  ((rc == 0)) || return 1
  _tear_kwin /KWin reconfigure >/dev/null || return 1
}

# _tear_rule_remove_all: remove every [bass-tearing-*] group (bass boost
# restore-session, when no game runs), then tell KWin.
_tear_rule_remove_all() {
  local rc=0
  _tear_locked _tear_rules_rewrite all || rc=$?
  ((rc == 3)) && return 0
  ((rc == 0)) || return 1
  _tear_kwin /KWin reconfigure >/dev/null || return 1
}

# _tear_rule_teardown <pid>: the teardown hook. Removes the group the game's
# record names in TEAR_GROUP, unless another running game of the same app id
# still uses it (that game's own teardown removes it). Idempotent.
_tear_rule_teardown() {
  local pid="$1" g id f o
  g="$(bass_run_get "$pid" TEAR_GROUP)" || return 0
  [[ "$g" =~ ^bass-tearing-([0-9]{1,10})$ ]] || return 0
  id="${BASH_REMATCH[1]}"
  for f in "$(bass_run_dir)"/*; do
    o="${f##*/}"
    [[ "$o" =~ ^[0-9]+$ && "$o" != "$pid" && -f "$f" ]] || continue
    kill -0 "$o" 2>/dev/null || continue
    [[ "$(bass_run_get "$o" TEAR_GROUP)" == "$g" ]] && return 0
  done
  _tear_rule_remove "$id"
}

# _tear_winclass_cleanup: unload the winclass script and remove its file, once
# (globals: the EXIT trap runs after the helper's locals are gone).
_tear_winclass_cleanup() {
  [[ -n "${_tear_wc_js:-}" ]] || return 0
  local js="$_tear_wc_js"
  _tear_wc_js=""
  _tear_kwin /Scripting org.kde.kwin.Scripting.unloadScript "bass-winclass-$_tear_wc_tok" >/dev/null
  rm -f "$js"
}

# bass_helper_winclass <pid>: the winclass helper (bass_run_helper, 60 s into
# a native game with tearing on and no WINCLASS yet). Loads a one-shot KWin
# script through org.kde.kwin.Scripting that prints, for each window whose pid
# is in the game's process tree, "bass-winclass:<token>:<resourceClass>"
# (fullscreen windows first); reads it back from KWin's journal and stores the
# first class as WINCLASS. The random token keeps another run's lines out.
# console.info: KWin's script engine has the Qt console extension, and an
# info message passes the default log filter where debug may not. Idempotent:
# each run has its own token, script file and script name, and the class is
# written by an atomic rename (bass_game_auto_set). 1 if no class was found.
# Stopped midway (the teardown stops the helper's unit), it still unloads its
# script and removes the file (TERM and EXIT traps).
bass_helper_winclass() {
  local pid="$1" appid p pids="" tok js since sid cls="" try
  appid="$(bass_run_get "$pid" APPID)" || return 0
  _game_valid_id "$appid" && ((10#$appid > 0)) || return 0
  appid=$((10#$appid))
  bass_game_load "$appid"
  [[ -z "$G_WINCLASS" ]] || return 0
  while IFS= read -r p; do
    [[ "$p" =~ ^[0-9]+$ ]] && pids+="${pids:+, }$p"
  done < <(bass_game_tree_pids "$pid")
  [[ -n "$pids" ]] || return 0
  tok="$(od -An -N8 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')"
  [[ "$tok" =~ ^[0-9a-f]{16}$ ]] || return 1
  js="$(_tear_rt)/winclass-$tok.js"
  mkdir -p "${js%/*}" 2>/dev/null || return 1
  _tear_wc_tok="$tok" _tear_wc_js="$js"
  trap _tear_winclass_cleanup EXIT
  trap '_tear_winclass_cleanup; exit 143' TERM
  cat >"$js" 2>/dev/null <<JS || { _tear_winclass_cleanup; return 1; }
// Bass: the window class of game $appid (one-shot; bass-game winclass helper)
(function () {
  var pids = [$pids];
  var ws = workspace.windowList();
  var out = [];
  for (var i = 0; i < ws.length; i++) {
    var w = ws[i];
    if (pids.indexOf(w.pid) < 0 || !w.resourceClass) continue;
    if (w.fullScreen) out.unshift(w.resourceClass); else out.push(w.resourceClass);
  }
  for (var j = 0; j < out.length; j++) console.info("bass-winclass:$tok:" + out[j]);
})();
JS
  since="$(date '+%Y-%m-%d %H:%M:%S')"
  sid="$(_tear_kwin /Scripting org.kde.kwin.Scripting.loadScript "$js" "bass-winclass-$tok")"
  if [[ "$sid" =~ ^[0-9]+$ ]] && _tear_kwin "/Scripting/Script$sid" org.kde.kwin.Script.run >/dev/null; then
    for try in 1 2 3 4 5; do
      cls="$(env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 5 journalctl --user -u plasma-kwin_wayland.service \
        -o cat --since "$since" </dev/null 2>/dev/null | grep -o "bass-winclass:$tok:[^[:space:]]*" | head -n1)"
      cls="${cls#"bass-winclass:$tok:"}"
      [[ -n "$cls" ]] && break
      ((try < 5)) && sleep 1
    done
  fi
  _tear_winclass_cleanup
  [[ "$cls" =~ ^[A-Za-z0-9._-]{1,128}$ ]] || return 1
  bass_game_auto_set "$appid" WINCLASS "$cls"
}
