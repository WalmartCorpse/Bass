#!/usr/bin/env bash
# bass game list|show|set|reset|add|remove|proton|report|sound|prompt - game
# helper and profiles.
# shellcheck shell=bash
#
# One Steam launch option per game, `bass-game %command%`, hands the game to
# bass_game_run (bin/bass-game), which reads that game's Bass profile at
# launch. So a profile change never needs Steam closed; only `add`/`remove`
# (the launch option itself) and `proton` (Steam's per-game compatibility
# tool) edit Steam's files and refuse while Steam runs.
#
# Profiles: ~/.config/bass/games/<appid>.conf (KEY=value), else the Bass
# default in /usr/share/bass/games/<appid>.conf, else all defaults.
#   ARGS        extra arguments for the game, e.g. -dx11 (DX11 instead of DX12)
#   ULTRAWIDE   off | center (16:9 in the middle) | stretch | native (2560x1080), via gamescope
#   MANGOHUD    0|1   FPS overlay (Shift_L+F2 records a log for `bass game report`)
#   BOOST       0|1   Bass Boost while the game runs (back off when it exits,
#                     unless Boost was already on before). Default 1 (1.3):
#                     every game that starts through Bass gets Boost
#   SURROUND    0|1   the Bass 7.1 (hear-better's virtual surround). Default 1
#   SOUND       auto | competitive | full. Default auto: competitive tuning
#               (footsteps and callouts clearer) for a game on the competitive
#               list (/usr/share/bass/games/competitive.list), full sound for
#               the rest. `bass game sound <appid>` prints where the game's
#               sound goes: surround | comp | stereo (SURROUND=0) | none
#               (hear-better off: bass-game routes nothing)
#   FRAMEGEN    0|1   lsfg-vk frame generation (needs Lossless Scaling on Steam)
#   FRAMEGEN_MULT 2|3|4
#   DLSS        0|1   newest DLSS presets + DLL update (CachyOS dlss-swapper set)
#   FPS_CAP     off | auto | 30-1000  frame cap via MangoHud's limiter (overlay
#               stays hidden unless MANGOHUD=1). auto = the game screen's
#               refresh rate minus 3 (`bass display cap`): with adaptive sync
#               that keeps games inside the VRR range, no V-Sync lag, no tearing
#   PROTON      Steam compatibility tool name (applied by `bass game add` and
#               `bass game proton`, while Steam is closed)
#   SCHED       auto | on | off   game scheduler (auto = on)
#   GPU_LOCK    auto | on | off   GPU clock lock (auto = on for a game on the
#   TEARING     auto | on | off   tearing rule     competitive list, else off)
#   NTSYNC      0|1   Wine's NTSync for the game. Default 1
#   PRIORITY    0|1   game priority while it runs. Default 1
#   STUTTER     0|1   watch for stutter causes while the game runs. Default 0
#   TUNED       empty | YYYY-MM-DD  when `bass tune` last finished this game
# Bass writes two more keys itself, to ~/.local/state/bass/games/<appid>.auto
# and never to the profile (a profile file would close the game-start window,
# which opens only for a game without one): PROTON_RUN (the Proton tool that
# worked, a tool directory name) and WINCLASS (the game's window class).
# `bass game set <id> proton_run=...` writes there too. `bass game reset`
# removes PROTON_RUN and keeps WINCLASS. NTSync's last result is in
# ~/.local/state/bass/games/<appid>.last, one KEY=value per line:
#   NTSYNC=in use|not in use
#   DATE=YYYY-MM-DD
# Ban safety: FRAMEGEN and DLSS hook into the game, so they are only ever on
# for a game whose profile turns them on; bass-game sets DISABLE_LSFGVK=1
# otherwise. Nothing here touches game files or memory.

BASS_GAME_KEYS=(NAME ARGS ULTRAWIDE MANGOHUD BOOST SURROUND SOUND FRAMEGEN FRAMEGEN_MULT DLSS FPS_CAP PROTON
  SCHED GPU_LOCK TEARING NTSYNC PRIORITY STUTTER TUNED)
BASS_GAME_AUTO_KEYS=(PROTON_RUN WINCLASS)

_game_dir() { bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/bass/games"; }
_game_sysdir() { bass_path /usr/share/bass/games; }

# _game_steam_root: the main Steam folder (with steamapps), real path.
_game_steam_root() {
  local r
  for r in "${XDG_DATA_HOME:-$HOME/.local/share}/Steam" "$HOME/.steam/steam"; do
    [[ -d "$(bass_path "$r")/steamapps" ]] && { printf '%s\n' "$r"; return 0; }
  done
  return 1
}

# _game_libraries: every Steam library's steamapps dir (with BASS_ROOT).
_game_libraries() {
  local root vdf p
  root="$(_game_steam_root)" || return 0
  printf '%s\n' "$(bass_path "$root")/steamapps"
  vdf="$(bass_path "$root")/steamapps/libraryfolders.vdf"
  [[ -f "$vdf" ]] || return 0
  sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$vdf" | while IFS= read -r p; do
    [[ "$p" == "$root" || ! -d "$(bass_path "$p")/steamapps" ]] || printf '%s\n' "$(bass_path "$p")/steamapps"
  done
}

_game_statedir() { bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/games"; }
_game_autofile() { printf '%s/%s.auto\n' "$(_game_statedir)" "$1"; }

# _game_lastfile <appid>: where a game run leaves its NTSync result.
_game_lastfile() { printf '%s/%s.last\n' "$(_game_statedir)" "$1"; }

_game_valid_id() { [[ "$1" =~ ^[0-9]{1,10}$ ]]; }

# _game_profile_file <appid>: the profile in effect (user, else Bass default).
_game_profile_file() {
  local u s
  u="$(_game_dir)/$1.conf"
  s="$(_game_sysdir)/$1.conf"
  if [[ -f "$u" ]]; then printf '%s\n' "$u"
  elif [[ -f "$s" ]]; then printf '%s\n' "$s"
  fi
}

# bass_game_migrate: once per user, the 1.3 change of the BOOST default.
# 1.2's `bass game set` wrote every key, so every profile from before 1.3 has
# BOOST=0 whether or not the owner chose it; 1.3 gives every game Boost.
# The first 1.3 run (any `bass game` command, or bass-game) turns those into
# BOOST=1 and leaves a marker, so a BOOST=0 set later is never flipped.
# Only the owner's profiles; never fails (a game must start regardless).
bass_game_migrate() {
  local mk f
  mk="$(bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/game-boost-migrated")"
  [[ -e "$mk" ]] && return 0
  for f in "$(_game_dir)"/*.conf; do
    [[ -f "$f" ]] || continue
    grep -qx 'BOOST=0' "$f" 2>/dev/null || continue
    sed -i 's/^BOOST=0$/BOOST=1/' "$f" 2>/dev/null || return 0
  done
  mkdir -p "${mk%/*}" 2>/dev/null && echo "1.3" >"$mk" 2>/dev/null
  return 0
}

# bass_game_load <appid>: set G_<KEY> variables (defaults, then the profile).
# The file is parsed, never sourced.
# shellcheck disable=SC2034  # G_* are read by bin/bass-game and _game_show
bass_game_load() {
  local f k v line
  G_NAME="" G_ARGS="" G_ULTRAWIDE=off G_MANGOHUD=0 G_BOOST=1 G_SURROUND=1 G_SOUND=auto
  G_FRAMEGEN=0 G_FRAMEGEN_MULT=2 G_DLSS=0 G_FPS_CAP=off G_PROTON=""
  G_SCHED=auto G_GPU_LOCK=auto G_TEARING=auto G_NTSYNC=1 G_PRIORITY=1
  G_STUTTER=0 G_TUNED=""
  G_PROTON_RUN="" G_WINCLASS=""
  f="$(_game_profile_file "$1")"
  if [[ -n "$f" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" =~ ^([A-Z_]+)=(.*)$ ]] || continue
      k="${BASH_REMATCH[1]}"
      v="${BASH_REMATCH[2]}"
      _game_is_auto_key "$k" && continue
      _game_check "$k" "$v" 2>/dev/null || continue
      printf -v "G_$k" '%s' "$v"
    done <"$f"
  fi
  # Bass's own keys, after the profile (never in it)
  f="$(_game_autofile "$1")"
  [[ -f "$f" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^([A-Z_]+)=(.*)$ ]] || continue
    k="${BASH_REMATCH[1]}"
    v="${BASH_REMATCH[2]}"
    _game_is_auto_key "$k" || continue
    _game_check "$k" "$v" 2>/dev/null || continue
    printf -v "G_$k" '%s' "$v"
  done <"$f"
}

_game_bool() { if [[ "$1" == 1 ]]; then echo true; else echo false; fi; }

_game_is_auto_key() {
  local k
  for k in "${BASS_GAME_AUTO_KEYS[@]}"; do
    [[ "$k" == "$1" ]] && return 0
  done
  return 1
}

# bass_game_auto_set <appid> <KEY> <value>: write one of Bass's own keys
# (PROTON_RUN, WINCLASS) to the .auto file, atomically. An empty value removes
# the key; the file goes when it is empty.
bass_game_auto_set() {
  local id="$1" key="$2" val="$3" f tmp k line v
  local -A cur=()
  _game_valid_id "$id" || return 2
  _game_is_auto_key "$key" || { echo "bass game: not a Bass-written key: $key" >&2; return 2; }
  [[ -z "$val" ]] || _game_check "$key" "$val" || return 2
  f="$(_game_autofile "$id")"
  if [[ -f "$f" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" =~ ^([A-Z_]+)=(.*)$ ]] || continue
      k="${BASH_REMATCH[1]}"
      v="${BASH_REMATCH[2]}"
      _game_is_auto_key "$k" || continue
      _game_check "$k" "$v" 2>/dev/null || continue
      cur[$k]="$v"
    done <"$f"
  fi
  if [[ -n "$val" ]]; then cur[$key]="$val"; else unset "cur[$key]"; fi
  if ((${#cur[@]} == 0)); then
    rm -f "$f"
    return 0
  fi
  mkdir -p "${f%/*}" || return 1
  tmp="$f.tmp.$$"
  {
    for k in "${BASS_GAME_AUTO_KEYS[@]}"; do
      v="${cur[$k]:-}"
      [[ -z "$v" ]] || printf '%s=%s\n' "$k" "$v"
    done
  } >"$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$f" || { rm -f "$tmp"; return 1; }
}

# bass_game_resolve <appid>: after bass_game_load, set GE_SCHED, GE_GPU_LOCK
# and GE_TEARING to 1|0. on = 1, off = 0. auto: the scheduler is on; GPU lock
# and tearing are on only for a game on the competitive list. The scheduler
# and the GPU lock come only through Bass Boost, so BOOST=0 makes both 0.
# shellcheck disable=SC2034  # GE_* are read by bin/bass-game and `bass boost`
bass_game_resolve() {
  local comp=0
  bass_game_is_competitive "$1" && comp=1
  case "$G_SCHED" in on | auto) GE_SCHED=1 ;; *) GE_SCHED=0 ;; esac
  case "$G_GPU_LOCK" in on) GE_GPU_LOCK=1 ;; off) GE_GPU_LOCK=0 ;; *) GE_GPU_LOCK=$comp ;; esac
  case "$G_TEARING" in on) GE_TEARING=1 ;; off) GE_TEARING=0 ;; *) GE_TEARING=$comp ;; esac
  if [[ "$G_BOOST" != 1 ]]; then
    GE_SCHED=0
    GE_GPU_LOCK=0
  fi
}

# bass_game_boost_flags: after bass_game_resolve, print the `bass boost on`
# flags for this game on one line: --game, plus --sched and --gpu-lock when
# the game wants them.
bass_game_boost_flags() {
  local f="--game"
  [[ "${GE_SCHED:-0}" == 1 ]] && f+=" --sched"
  [[ "${GE_GPU_LOCK:-0}" == 1 ]] && f+=" --gpu-lock"
  printf '%s\n' "$f"
}

# _game_ntsync_last <appid>: "in use" | "not in use" | "" from the .last file.
_game_ntsync_last() {
  local f line v=""
  f="$(_game_lastfile "$1")"
  [[ -f "$f" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^NTSYNC=(in\ use|not\ in\ use)$ ]] && v="${BASH_REMATCH[1]}"
  done <"$f"
  printf '%s\n' "$v"
}

# bass_helper_ntsync <pid>: the ntsync helper (bass_run_helper, 30 s into the
# game): write NTSYNC=in use|not in use and DATE= to the game's .last file.
# "in use" when a process of the game's tree holds /dev/ntsync open (reads
# only /proc/<pid>/fd links, never game memory). Writes nothing when the game
# has no app id or no process is left. Idempotent: the file is replaced whole
# by an atomic rename, so a killed earlier run cannot leave half a file.
bass_helper_ntsync() {
  local pid="$1" id p fd f tmp state="not in use" seen=0
  id="$(bass_run_get "$pid" APPID)" || return 0
  _game_valid_id "$id" && ((10#$id > 0)) || return 0
  while IFS= read -r p; do
    [[ "$p" =~ ^[0-9]+$ ]] || continue
    seen=1
    for fd in "$(bass_path /proc)/$p/fd"/*; do
      if [[ "$(readlink "$fd" 2>/dev/null)" == /dev/ntsync ]]; then
        state="in use"
        break 2
      fi
    done
  done < <(bass_game_tree_pids "$pid")
  ((seen)) || return 0
  f="$(_game_lastfile "$((10#$id))")"
  tmp="$f.$$.tmp"
  if mkdir -p "${f%/*}" 2>/dev/null &&
    printf 'NTSYNC=%s\nDATE=%s\n' "$state" "$(date +%F)" >"$tmp" 2>/dev/null &&
    mv -f "$tmp" "$f" 2>/dev/null; then
    return 0
  fi
  rm -f "$tmp" 2>/dev/null
  return 1
}

# _game_check <KEY> <value>: 0 if allowed.
_game_check() {
  case "$1" in
    NAME) [[ ${#2} -le 120 && ! "$2" =~ [[:cntrl:]] ]] ;;
    ARGS) [[ ${#2} -le 300 && "$2" =~ ^[A-Za-z0-9\ _.,:=+/-]*$ ]] ;;
    ULTRAWIDE) [[ "$2" =~ ^(off|center|stretch|native)$ ]] ;;
    MANGOHUD | BOOST | SURROUND | FRAMEGEN | DLSS) [[ "$2" =~ ^[01]$ ]] ;;
    SOUND) [[ "$2" =~ ^(auto|competitive|full)$ ]] ;;
    FRAMEGEN_MULT) [[ "$2" =~ ^[234]$ ]] ;;
    FPS_CAP) [[ "$2" =~ ^(off|auto)$ ]] || { [[ "$2" =~ ^[1-9][0-9]{1,3}$ ]] && (($2 >= 30 && $2 <= 1000)); } ;;
    PROTON | PROTON_RUN) [[ -z "$2" || "$2" =~ ^[A-Za-z0-9._\ +-]{1,64}$ ]] ;;
    SCHED | GPU_LOCK | TEARING) [[ "$2" =~ ^(auto|on|off)$ ]] ;;
    NTSYNC | PRIORITY | STUTTER) [[ "$2" =~ ^[01]$ ]] ;;
    TUNED) [[ "$2" =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2})?$ ]] ;;
    WINCLASS) [[ "$2" =~ ^[A-Za-z0-9._-]{1,128}$ ]] ;;
    *) return 1 ;;
  esac || { echo "bass game: bad value for $1: $2" >&2; return 1; }
}

_game_name() {
  local lib f
  while IFS= read -r lib; do
    f="$lib/appmanifest_$1.acf"
    [[ -f "$f" ]] && { sed -n 's/^[[:space:]]*"name"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$f" | head -n1; return 0; }
  done < <(_game_libraries)
  return 0
}

# _game_is_tool <appid> <name>: 0 for a Steam tool (Proton, Steam Linux Runtime,
# Steamworks redistributables), which are not games: hidden from `bass game
# list`, never given the launch option.
_game_is_tool() {
  case "$1" in
    228980 | 1070560 | 1391110 | 1628350 | 1493710) return 0 ;;
  esac
  [[ "$2" =~ ^(Proton |Steam\ Linux\ Runtime) ]]
}

# bass_game_is_competitive <appid>: 0 if the appid is on Bass's competitive
# list (one appid per line, "# name" comments).
bass_game_is_competitive() {
  local f id rest
  _game_valid_id "$1" || return 1
  f="$(_game_sysdir)/competitive.list"
  [[ -f "$f" ]] || return 1
  while read -r id rest || [[ -n "$id" ]]; do
    [[ "$id" == "$1" ]] && return 0
  done <"$f"
  return 1
}

# _game_hear_on: 0 while hear-better is on (the way `bass audio hear status`
# tells: its PipeWire drop-in exists).
_game_hear_on() {
  [[ -f "$(bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/pipewire/pipewire.conf.d/60-bass-hear.conf")" ]]
}

# bass_game_sound <appid>: print where the game's sound goes, from the loaded
# profile (call bass_game_load first): surround | comp | stereo | none.
# The value is the bass.game.sound property that the hear-better pulse rules
# match. SURROUND=0 is stereo whatever SOUND says (the stereo sink has the
# correction only). none = hear-better off, so nothing is routed.
bass_game_sound() {
  if ! _game_hear_on; then
    echo none
  elif [[ "$G_SURROUND" == 0 ]]; then
    echo stereo
  else
    case "$G_SOUND" in
      competitive) echo comp ;;
      full) echo surround ;;
      *) if bass_game_is_competitive "$1"; then echo comp; else echo surround; fi ;;
    esac
  fi
}

_game_sound() {
  _game_valid_id "$1" || { echo "bass game: bad app id: $1" >&2; return 2; }
  bass_game_load "$1"
  bass_game_sound "$1"
}

# _game_installed: "<appid><TAB><name>" for every installed game, once each,
# Steam tools left out.
_game_installed() {
  local lib f id name seen=" "
  while IFS= read -r lib; do
    for f in "$lib"/appmanifest_*.acf; do
      [[ -f "$f" ]] || continue
      id="${f##*/appmanifest_}"
      id="${id%.acf}"
      _game_valid_id "$id" || continue
      [[ "$seen" == *" $id "* ]] && continue
      seen+="$id "
      name="$(sed -n 's/^[[:space:]]*"name"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$f" | head -n1)"
      _game_is_tool "$id" "$name" && continue
      printf '%s\t%s\n' "$id" "$name"
    done
  done < <(_game_libraries)
}

# _game_userconfigs: every Steam user's localconfig.vdf, one per line.
_game_userconfigs() {
  local root f
  root="$(_game_steam_root)" || return 0
  for f in "$(bass_path "$root")"/userdata/*/config/localconfig.vdf; do
    [[ -f "$f" ]] && printf '%s\n' "$f"
  done
  return 0
}

# _game_through: " id id ... " of the games whose launch option is
# bass-game %command% for every Steam user (none without a Steam user).
_game_through() {
  local f n=0 ids=""
  while IFS= read -r f; do
    n=$((n + 1))
    ids+="$(_game_edit launch-bass "$f" 2>/dev/null | sort -u)"$'\n'
  done < <(_game_userconfigs)
  ((n)) || { echo " "; return 0; }
  printf ' %s\n' "$(grep -E '^[0-9]+$' <<<"$ids" | sort | uniq -c | awk -v n="$n" '$1 == n {printf "%s ", $2}')"
}

_game_list() {
  local json="$1" id name out="" prof through tb
  through="$(_game_through)"
  while IFS=$'\t' read -r id name; do
    prof=false
    [[ -n "$(_game_profile_file "$id")" ]] && prof=true
    tb=false
    [[ "$through" == *" $id "* ]] && tb=true
    if ((json)); then
      out+="${out:+,}{\"appid\":\"$id\",\"name\":$(jq -Rn --arg n "$name" '$n'),\"profile\":$prof,\"through_bass\":$tb}"
    else
      printf '%-10s %-5s %s\n' "$id" "$([[ "$prof" == true ]] && echo '*' || echo '')" "$name"
    fi
  done < <(_game_installed)
  ((json)) && printf '{"games":[%s]}\n' "$out"
  return 0
}

_game_show() {
  local id="$1" json="$2" k v out=""
  _game_valid_id "$id" || { echo "bass game: bad app id: $id" >&2; return 2; }
  bass_game_load "$id"
  [[ -n "$G_NAME" ]] || G_NAME="$(_game_name "$id")"
  if ((json)); then
    for k in "${BASS_GAME_KEYS[@]}" "${BASS_GAME_AUTO_KEYS[@]}"; do
      v="G_$k"
      out+="${out:+,}\"${k,,}\":$(jq -Rn --arg v "${!v}" '$v')"
    done
    # the label for the Games page's Proton line (the crash notification's rule)
    v=""
    if [[ -n "$G_PROTON_RUN" ]]; then
      # shellcheck disable=SC1091
      v="$(. "$BASS_LIB/game-proton.sh" && bass_proton_run_label "$G_PROTON_RUN")"
    fi
    out+=",\"proton_run_label\":$(jq -Rn --arg v "$v" '$v')"
    bass_game_resolve "$id"
    out+=",\"ntsync_last\":$(jq -Rn --arg v "$(_game_ntsync_last "$id")" '$v')"
    out+=",\"effective\":{\"sched\":$(_game_bool "$GE_SCHED"),\"gpu_lock\":$(_game_bool "$GE_GPU_LOCK"),\"tearing\":$(_game_bool "$GE_TEARING")}"
    # competitive: on Bass's competitive list (what SOUND=auto follows; the
    # game-start window never offers frame generation for such a game)
    if bass_game_is_competitive "$id"; then out+=',"competitive":true'; else out+=',"competitive":false'; fi
    printf '{"appid":"%s",%s}\n' "$id" "$out"
  else
    echo "Game $id ${G_NAME:+($G_NAME)}"
    for k in "${BASS_GAME_KEYS[@]:1}" "${BASS_GAME_AUTO_KEYS[@]}"; do
      v="G_$k"
      printf '  %-14s %s\n' "${k,,}" "${!v:-(none)}"
    done
    printf '  %-14s %s\n' ntsync_last "$(v="$(_game_ntsync_last "$id")"; printf '%s' "${v:-(none)}")"
  fi
}

_game_set() {
  local id="$1" kv k v f tmp line oldproton proton_run_given=0 profile_given=0
  local -a autos=()
  shift
  _game_valid_id "$id" || { echo "bass game: bad app id: $id" >&2; return 2; }
  (($#)) || { echo "Usage: bass game set <appid> key=value ..." >&2; return 2; }
  for kv in "$@"; do
    [[ "$kv" == *=* ]] || { echo "bass game: expected key=value, got: $kv" >&2; return 2; }
    k="${kv%%=*}"
    k="${k^^}"
    v="${kv#*=}"
    if _game_is_auto_key "$k"; then
      # an empty value would remove the key; `set` only sets
      [[ -n "$v" ]] || { echo "bass game: bad value for $k: (empty)" >&2; return 2; }
    fi
    _game_check "$k" "$v" || return 2
  done
  bass_game_load "$id"
  [[ -n "$G_NAME" ]] || G_NAME="$(_game_name "$id")"
  oldproton="$G_PROTON"
  for kv in "$@"; do
    k="${kv%%=*}"
    k="${k^^}"
    v="${kv#*=}"
    if _game_is_auto_key "$k"; then
      autos+=("$k=$v")
      [[ "$k" != PROTON_RUN ]] || proton_run_given=1
    else
      profile_given=1
      printf -v "G_$k" '%s' "$v"
    fi
  done
  # a new PROTON makes the old PROTON_RUN stale (it was picked for the old one)
  if ((profile_given && !proton_run_given)) && [[ "$G_PROTON" != "$oldproton" ]]; then
    autos+=("PROTON_RUN=")
  fi
  for kv in "${autos[@]}"; do
    bass_game_auto_set "$id" "${kv%%=*}" "${kv#*=}" || bass_die 1 "could not write Bass's state for game $id"
    printf -v "G_${kv%%=*}" '%s' "${kv#*=}"
  done
  if ((profile_given)); then
    f="$(_game_dir)/$id.conf"
    mkdir -p "${f%/*}" || bass_die 1 "cannot create ${f%/*}"
    tmp="$f.tmp.$$"
    {
      echo "# Bass game profile (bass game set $id key=value; bass game reset $id)"
      for k in "${BASS_GAME_KEYS[@]}"; do
        line="G_$k"
        printf '%s=%s\n' "$k" "${!line}"
      done
    } >"$tmp" || bass_die 1 "could not write $f"
    mv -f "$tmp" "$f" || bass_die 1 "could not write $f"
  fi
  if [[ "$G_FRAMEGEN" == 1 || "$G_DLSS" == 1 ]]; then
    echo "Note: frame generation and the DLSS override hook into the game. Use them only in games without online anti-cheat." >&2
  fi
  _game_show "$id" 0
}

_game_reset() {
  local id="$1"
  _game_valid_id "$id" || { echo "bass game: bad app id: $id" >&2; return 2; }
  rm -f "$(_game_dir)/$id.conf" "$(_game_statedir)/$id.audio"
  # Bass's own PROTON_RUN goes with the profile; WINCLASS is kept (it is a fact
  # about the game, not a choice)
  bass_game_auto_set "$id" PROTON_RUN "" || true
  echo "Game $id: back to the Bass defaults."
}

_game_steam_running() {
  pgrep -u "$(id -u)" -x steam >/dev/null 2>&1
}

_game_edit() { "${BASS_STEAM_EDIT:-/usr/lib/bass/bass-steam-edit}" "$@"; }

# _game_launch <add|remove> <appid>: edit every Steam user's localconfig.vdf.
_game_launch() {
  local mode="$1" id="$2" root f n=0 rc
  _game_valid_id "$id" || { echo "bass game: bad app id: $id" >&2; return 2; }
  root="$(_game_steam_root)" || bass_die 3 "Steam is not set up yet"
  _game_steam_running && bass_die 1 "Steam is running. Quit Steam (Steam > Exit) and try again; Steam rewrites its settings when it closes."
  for f in "$(bass_path "$root")"/userdata/*/config/localconfig.vdf; do
    [[ -f "$f" ]] || continue
    rc=0
    _game_edit "launch-$mode" "$f" "$id" || rc=$?
    ((rc == 0)) || bass_die 1 "could not edit $f (left unchanged)"
    n=$((n + 1))
  done
  ((n)) || bass_die 3 "no Steam user found; start Steam and log in once first"
  if [[ "$mode" == add ]]; then
    echo "Game $id now starts through Bass (launch option: bass-game %command%)."
    bass_game_load "$id"
    if [[ -n "$G_PROTON" ]]; then
      _game_proton "$id" || return $?
    fi
  else
    echo "Game $id starts without Bass again."
  fi
}

# _game_add_all: the launch option for every installed game not yet through
# Bass (for every Steam user), Steam tools skipped; a game's profile PROTON is
# applied like `bass game add` does. Steam must be closed. Idempotent: a game
# already through Bass is not touched, so a second run writes nothing.
# Exit codes: 3 Steam is not set up, 4 Steam is running, 1 a file could not be
# changed.
_game_add_all() {
  local root f id name through n=0 rc line
  local -a cfgs=() todo=()
  root="$(_game_steam_root)" || bass_die 3 "Steam is not set up yet"
  _game_steam_running && bass_die 4 "Steam is running. Quit Steam (Steam > Exit) and try again; Steam rewrites its settings when it closes."
  mapfile -t cfgs < <(_game_userconfigs)
  ((${#cfgs[@]})) || bass_die 3 "no Steam user found; start Steam and log in once first"
  through="$(_game_through)"
  mapfile -t todo < <(_game_installed | while IFS=$'\t' read -r id name; do
    [[ "$through" == *" $id "* ]] || printf '%s\t%s\n' "$id" "$name"
  done)
  # One copy of each file from before this run (each run refreshes it; the
  # one-time <file>.bass-backup of bass-steam-edit stays the oldest).
  if ((${#todo[@]})); then
    for f in "${cfgs[@]}"; do
      cp -p -- "$f" "$f.bass-backup-addall" || bass_die 1 "could not back up $f; nothing changed"
    done
  fi
  for line in "${todo[@]}"; do
    id="${line%%$'\t'*}"
    name="${line#*$'\t'}"
    for f in "${cfgs[@]}"; do
      rc=0
      _game_edit launch-add "$f" "$id" || rc=$?
      ((rc == 0)) || bass_die 1 "could not edit $f (left unchanged); $n games were added before it"
    done
    echo "  $name ($id)"
    n=$((n + 1))
    bass_game_load "$id"
    if [[ -n "$G_PROTON" ]]; then
      _game_proton "$id" >/dev/null || return $?
    fi
  done
  if ((n == 0)); then
    echo "Every installed game already starts through Bass."
  elif ((n == 1)); then
    echo "1 game now starts through Bass (launch option: bass-game %command%)."
  else
    echo "$n games now start through Bass (launch option: bass-game %command%)."
  fi
}

# GAME_PROMPT in bass.conf (on|off, default on): whether bass-game shows the
# game-start window for a game without a profile. bass_game_prompt_on: 0 if
# on; `bass game prompt [on|off]` prints or sets it.
bass_game_prompt_on() { [[ "$(bass_conf_get GAME_PROMPT | tail -n1)" != off ]]; }
_game_prompt() {
  case "${1:-}" in
    "") if bass_game_prompt_on; then echo on; else echo off; fi ;;
    on | off) bass_conf_set GAME_PROMPT "$1" || bass_die 1 "could not write bass.conf"
      echo "$1" ;;
    *) echo "Usage: bass game prompt [on|off]" >&2; return 2 ;;
  esac
}

# _game_proton <appid>: apply the profile's PROTON to Steam's config.vdf.
_game_proton() {
  local id="$1" root cfg rc=0
  _game_valid_id "$id" || { echo "bass game: bad app id: $id" >&2; return 2; }
  root="$(_game_steam_root)" || bass_die 3 "Steam is not set up yet"
  cfg="$(bass_path "$root")/config/config.vdf"
  [[ -f "$cfg" ]] || bass_die 3 "Steam has no config yet; start Steam once first"
  _game_steam_running && bass_die 1 "Steam is running. Quit Steam and try again."
  bass_game_load "$id"
  _game_edit proton "$cfg" "$id" "$G_PROTON" || rc=$?
  ((rc == 0)) || bass_die 1 "could not edit Steam's config.vdf (left unchanged)"
  echo "Game $id compatibility tool: ${G_PROTON:-Steam default}"
}

_game_logdir() { bass_path "${XDG_DATA_HOME:-$HOME/.local/share}/bass/mangohud"; }

# bass_framestats_path: the frame-time helper (libexec/bass-framestats,
# installed beside the libraries as /usr/lib/bass/bass-framestats), shared by
# `bass game report` and `bass bench`. BASS_FRAMESTATS overrides it; from the
# source tree it is ../libexec/ next to lib/.
bass_framestats_path() {
  if [[ -n "${BASS_FRAMESTATS:-}" ]]; then
    printf '%s\n' "$BASS_FRAMESTATS"
  elif [[ -f "$BASS_LIB/bass-framestats" ]]; then
    printf '%s\n' "$BASS_LIB/bass-framestats"
  else
    printf '%s\n' "$BASS_LIB/../libexec/bass-framestats"
  fi
}

# _game_newest <dir>...: the newest MangoHud log in the folders (never its
# _summary.csv, nor a hidden part-saved file).
_game_newest() {
  find "$@" -maxdepth 1 -type f -name '*.csv' ! -name '*_summary.csv' ! -name '.*' -printf '%T@ %p\n' 2>/dev/null |
    sort -rn | head -n1 | cut -d' ' -f2-
}

# _game_report <json 0|1> [<appid>|<log.csv>]: frame-time summary of a
# MangoHud CSV log, with the stutter causes when the detective watched that
# play (bass-framestats --causes). An all-digit argument is an app id: its
# newest log among its bench runs, tune runs and stutter logs. No argument:
# the newest log in the MangoHud folder.
_game_report() {
  local json="$1" a="${2:-}" f id det="" s c
  local data="${XDG_DATA_HOME:-$HOME/.local/share}/bass"
  # shellcheck source=packages/bass-cli/lib/game-detective.sh
  declare -F bass_detective_root >/dev/null || . "$BASS_LIB/game-detective.sh" 2>/dev/null || true
  declare -F bass_detective_root >/dev/null && det="$(bass_detective_root)"
  if [[ "$a" =~ ^[0-9]+$ ]]; then
    id="$a"
    [[ "$id" =~ ^[0-9]{1,10}$ ]] && id="$((10#$id))"
    f="$(_game_newest "$(bass_path "$data/bench/$id/runs")" "$(bass_path "$data/bench/$id/tune")" \
      "$(bass_path "$data/stutter/$id")")"
    [[ -n "$f" ]] || bass_die 3 'no log for this game yet: turn on "Find stutter causes" or press Measure, then play it'
    [[ -n "$det" ]] && det="$det/$id"
  elif [[ -z "$a" ]]; then
    f="$(_game_newest "$(_game_logdir)")"
    [[ -n "$f" ]] || bass_die 3 "no MangoHud log yet: in a game with MangoHud on, press Shift_L+F2 to start and stop a log"
  else
    f="$a"
  fi
  [[ -f "$f" ]] || bass_die 2 "no such file: $f"
  if [[ "$json" == 1 ]]; then
    s="$(python3 -I "$(bass_framestats_path)" "$f")" || return $?
  else
    s="$(python3 -I "$(bass_framestats_path)" --text "$f")" || return $?
  fi
  # the causes are an extra: anything wrong there leaves the plain report
  c=""
  [[ -n "$det" ]] && c="$(python3 -I "$(bass_framestats_path)" --causes "$f" "$det" 2>/dev/null)"
  jq -e '(.watched | type) == "boolean" and (.causes | type) == "array" and (.more | type) == "number"' \
    <<<"$c" >/dev/null 2>&1 || c='{"watched":false,"causes":[],"more":0}'
  if [[ "$json" == 1 ]]; then
    jq -c --argjson c "$c" --arg log "$f" '. + $c + {log: $log}' <<<"$s"
  else
    printf '%s\n' "$s"
    jq -r 'select(.watched) |
      if (.causes | length) > 0 then
        "Stutter causes:", (.causes[] | "  " + .text), (select(.more > 0) | "  (and \(.more) more spikes)")
      elif .unchecked_before then "Stutter causes: no stutters in the part Bass checked."
      else "Stutter causes: no stutters in this play." end,
      (.unchecked_before // empty | "  Spikes before \(.) weren'"'"'t checked: Bass keeps the last 2 hours of samples.")' \
      <<<"$c"
  fi
}

bass_game_main() {
  local json=0 a
  local -a args=()
  bass_game_migrate
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    list) _game_list "$json" ;;
    show) _game_show "${args[1]:-}" "$json" ;;
    set) _game_set "${args[@]:1}" ;;
    reset) _game_reset "${args[1]:-}" ;;
    add)
      if [[ "${args[1]:-}" == --all ]]; then _game_add_all; else _game_launch add "${args[1]:-}"; fi
      ;;
    remove) _game_launch remove "${args[1]:-}" ;;
    proton) _game_proton "${args[1]:-}" ;;
    report) _game_report "$json" "${args[1]:-}" ;;
    sound) _game_sound "${args[1]:-}" ;;
    prompt) _game_prompt "${args[1]:-}" ;;
    *)
      cat >&2 <<'USAGE'
Usage: bass game list [--json]
       bass game show <appid> [--json]
       bass game set <appid> key=value ...   (args ultrawide mangohud boost surround sound framegen framegen_mult dlss fps_cap proton
                                           sched gpu_lock tearing ntsync priority stutter tuned proton_run winclass)
       bass game reset <appid>
       bass game add|remove <appid>          (the Steam launch option; Steam must be closed)
       bass game add --all                   (every installed game not yet through Bass; Steam must be closed)
       bass game sound <appid>               (where its sound goes: surround|comp|stereo|none)
       bass game prompt [on|off]             (the game-start window for games without a profile)
       bass game proton <appid>              (apply the profile's Proton version; Steam must be closed)
       bass game report [<appid>|log.csv] [--json]
                                             (stutter report: a game's newest measured log, or a MangoHud log)
USAGE
      return 2
      ;;
  esac
}
