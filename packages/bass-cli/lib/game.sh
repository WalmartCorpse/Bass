#!/usr/bin/env bash
# bass game list|show|set|reset|add|remove|report - game helper and profiles.
# shellcheck shell=bash
#
# One Steam launch option per game, `bass-game %command%`, hands the game to
# bass_game_run (bin/bass-game), which reads that game's Bass profile at
# launch. So a profile change never needs Steam closed; only `add`/`remove`
# (the launch option itself) and `proton` (Steam's per-game compatibility
# tool) edit Steam's files and refuse while Steam runs.
#
# Profiles: ~/.config/bass/games/<appid>.conf (KEY=value), else the Bass
# default in /usr/share/bass/games/<appid>.conf, else all defaults (off).
#   ARGS        extra arguments for the game, e.g. -dx11 (DX11 instead of DX12)
#   ULTRAWIDE   off | center (16:9 in the middle) | stretch | native (2560x1080), via gamescope
#   MANGOHUD    0|1   FPS overlay (Shift_L+F2 records a log for `bass game report`)
#   BOOST       0|1   Bass Boost while the game runs (back off when it exits,
#                     unless Boost was already on before)
#   FRAMEGEN    0|1   lsfg-vk frame generation (needs Lossless Scaling on Steam)
#   FRAMEGEN_MULT 2|3|4
#   DLSS        0|1   newest DLSS presets + DLL update (CachyOS dlss-swapper set)
#   FPS_CAP     off | auto | 30-1000  frame cap via MangoHud's limiter (overlay
#               stays hidden unless MANGOHUD=1). auto = the game screen's
#               refresh rate minus 3 (`bass display cap`): with adaptive sync
#               that keeps games inside the VRR range, no V-Sync lag, no tearing
#   PROTON      Steam compatibility tool name (applied by `bass game add` and
#               `bass game proton`, while Steam is closed)
# Ban safety: FRAMEGEN and DLSS hook into the game, so they are only ever on
# for a game whose profile turns them on; bass-game sets DISABLE_LSFGVK=1
# otherwise. Nothing here touches game files or memory.

BASS_GAME_KEYS=(NAME ARGS ULTRAWIDE MANGOHUD BOOST FRAMEGEN FRAMEGEN_MULT DLSS FPS_CAP PROTON)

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

# bass_game_load <appid>: set G_<KEY> variables (defaults, then the profile).
# The file is parsed, never sourced.
# shellcheck disable=SC2034  # G_* are read by bin/bass-game and _game_show
bass_game_load() {
  local f k v line
  G_NAME="" G_ARGS="" G_ULTRAWIDE=off G_MANGOHUD=0 G_BOOST=0 G_FRAMEGEN=0 G_FRAMEGEN_MULT=2 G_DLSS=0 G_FPS_CAP=off G_PROTON=""
  f="$(_game_profile_file "$1")"
  [[ -n "$f" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^([A-Z_]+)=(.*)$ ]] || continue
    k="${BASH_REMATCH[1]}"
    v="${BASH_REMATCH[2]}"
    _game_check "$k" "$v" 2>/dev/null || continue
    printf -v "G_$k" '%s' "$v"
  done <"$f"
}

# _game_check <KEY> <value>: 0 if allowed.
_game_check() {
  case "$1" in
    NAME) [[ ${#2} -le 120 && ! "$2" =~ [[:cntrl:]] ]] ;;
    ARGS) [[ ${#2} -le 300 && "$2" =~ ^[A-Za-z0-9\ _.,:=+/-]*$ ]] ;;
    ULTRAWIDE) [[ "$2" =~ ^(off|center|stretch|native)$ ]] ;;
    MANGOHUD | BOOST | FRAMEGEN | DLSS) [[ "$2" =~ ^[01]$ ]] ;;
    FRAMEGEN_MULT) [[ "$2" =~ ^[234]$ ]] ;;
    FPS_CAP) [[ "$2" =~ ^(off|auto)$ ]] || { [[ "$2" =~ ^[1-9][0-9]{1,3}$ ]] && (($2 >= 30 && $2 <= 1000)); } ;;
    PROTON) [[ -z "$2" || "$2" =~ ^[A-Za-z0-9._\ +-]{1,64}$ ]] ;;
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

_game_list() {
  local json="$1" lib f id name out="" seen=" " prof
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
      prof=false
      [[ -n "$(_game_profile_file "$id")" ]] && prof=true
      if ((json)); then
        out+="${out:+,}{\"appid\":\"$id\",\"name\":$(jq -Rn --arg n "$name" '$n'),\"profile\":$prof}"
      else
        printf '%-10s %-5s %s\n' "$id" "$([[ "$prof" == true ]] && echo '*' || echo '')" "$name"
      fi
    done
  done < <(_game_libraries)
  ((json)) && printf '{"games":[%s]}\n' "$out"
  return 0
}

_game_show() {
  local id="$1" json="$2" k v out=""
  _game_valid_id "$id" || { echo "bass game: bad app id: $id" >&2; return 2; }
  bass_game_load "$id"
  [[ -n "$G_NAME" ]] || G_NAME="$(_game_name "$id")"
  if ((json)); then
    for k in "${BASS_GAME_KEYS[@]}"; do
      v="G_$k"
      out+="${out:+,}\"${k,,}\":$(jq -Rn --arg v "${!v}" '$v')"
    done
    printf '{"appid":"%s",%s}\n' "$id" "$out"
  else
    echo "Game $id ${G_NAME:+($G_NAME)}"
    for k in "${BASS_GAME_KEYS[@]:1}"; do
      v="G_$k"
      printf '  %-14s %s\n' "${k,,}" "${!v:-(none)}"
    done
  fi
}

_game_set() {
  local id="$1" kv k v f tmp line
  shift
  _game_valid_id "$id" || { echo "bass game: bad app id: $id" >&2; return 2; }
  (($#)) || { echo "Usage: bass game set <appid> key=value ..." >&2; return 2; }
  for kv in "$@"; do
    [[ "$kv" == *=* ]] || { echo "bass game: expected key=value, got: $kv" >&2; return 2; }
    k="${kv%%=*}"
    k="${k^^}"
    v="${kv#*=}"
    _game_check "$k" "$v" || return 2
  done
  bass_game_load "$id"
  [[ -n "$G_NAME" ]] || G_NAME="$(_game_name "$id")"
  for kv in "$@"; do
    k="${kv%%=*}"
    k="${k^^}"
    printf -v "G_$k" '%s' "${kv#*=}"
  done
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
  if [[ "$G_FRAMEGEN" == 1 || "$G_DLSS" == 1 ]]; then
    echo "Note: frame generation and the DLSS override hook into the game. Use them only in games without online anti-cheat." >&2
  fi
  _game_show "$id" 0
}

_game_reset() {
  local id="$1"
  _game_valid_id "$id" || { echo "bass game: bad app id: $id" >&2; return 2; }
  rm -f "$(_game_dir)/$id.conf"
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

# _game_report [file]: frame-time summary of a MangoHud CSV log (newest by default).
_game_report() {
  local json="$1" f="${2:-}"
  if [[ -z "$f" ]]; then
    f="$(find "$(_game_logdir)" -maxdepth 1 -name '*.csv' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -n1 | cut -d' ' -f2-)"
    [[ -n "$f" ]] || bass_die 3 "no MangoHud log yet: in a game with MangoHud on, press Shift_L+F2 to start and stop a log"
  fi
  [[ -f "$f" ]] || bass_die 2 "no such file: $f"
  python3 - "$f" "$json" <<'PY'
import csv, json, statistics, sys
path, as_json = sys.argv[1], sys.argv[2] == "1"
ft = []
with open(path, newline="", encoding="utf-8", errors="replace") as fh:
    rows = csv.reader(fh)
    col = None
    for row in rows:
        if col is None:
            if row and row[0].strip() == "fps" and "frametime" in [c.strip() for c in row]:
                col = [c.strip() for c in row].index("frametime")
            continue
        try:
            v = float(row[col])
        except (ValueError, IndexError):
            continue
        if v > 0:
            ft.append(v)
if len(ft) < 10:
    print("bass game: the log has too few frames to report", file=sys.stderr)
    sys.exit(3)
s = sorted(ft)
def pct(p):
    return s[min(len(s) - 1, int(len(s) * p))]
med = statistics.median(ft)
r = {
    "frames": len(ft),
    "avg_fps": round(1000.0 / statistics.mean(ft), 1),
    "low_1_fps": round(1000.0 / pct(0.99), 1),
    "low_01_fps": round(1000.0 / pct(0.999), 1),
    "spikes": sum(1 for v in ft if v > 2 * med),
    "worst_ms": round(s[-1], 1),
}
if as_json:
    print(json.dumps(r))
else:
    print(f"Frames: {r['frames']}")
    print(f"Average: {r['avg_fps']} FPS")
    print(f"1% low: {r['low_1_fps']} FPS   0.1% low: {r['low_01_fps']} FPS")
    print(f"Stutters (frames over twice the usual time): {r['spikes']}   worst frame: {r['worst_ms']} ms")
PY
}

bass_game_main() {
  local json=0 a
  local -a args=()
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
    add) _game_launch add "${args[1]:-}" ;;
    remove) _game_launch remove "${args[1]:-}" ;;
    proton) _game_proton "${args[1]:-}" ;;
    report) _game_report "$json" "${args[1]:-}" ;;
    *)
      cat >&2 <<'USAGE'
Usage: bass game list [--json]
       bass game show <appid> [--json]
       bass game set <appid> key=value ...   (args ultrawide mangohud boost framegen framegen_mult dlss proton)
       bass game reset <appid>
       bass game add|remove <appid>          (the Steam launch option; Steam must be closed)
       bass game proton <appid>              (apply the profile's Proton version; Steam must be closed)
       bass game report [log.csv] [--json]   (stutter report from a MangoHud log)
USAGE
      return 2
      ;;
  esac
}
