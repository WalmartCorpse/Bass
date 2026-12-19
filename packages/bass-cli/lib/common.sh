#!/usr/bin/env bash
# Bass CLI shared helpers. Sourced by bin/bass and by every module.
# shellcheck shell=bash

export BASS_VERSION="1.3.5"

# bass_path <abs-path>: prefix with $BASS_ROOT (empty in production).
bass_path() {
  printf '%s%s\n' "${BASS_ROOT:-}" "$1"
}

# bass_die <code> <msg>: print msg on stderr, exit with code.
bass_die() {
  local code="$1"
  shift
  printf 'bass: %s\n' "$*" >&2
  exit "$code"
}

# _bass_json_str <string>: print a JSON-escaped, quoted string.
_bass_json_str() {
  local s="$1" out="" c i
  local LC_ALL=C
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    # shellcheck disable=SC1003
    case "$c" in
      '"') out+='\"' ;;
      '\') out+='\\' ;;
      $'\n') out+='\n' ;;
      $'\r') out+='\r' ;;
      $'\t') out+='\t' ;;
      $'\b') out+='\b' ;;
      $'\f') out+='\f' ;;
      [[:cntrl:]]) out+="$(printf '\\u%04x' "'$c")" ;;
      *) out+="$c" ;;
    esac
  done
  printf '"%s"' "$out"
}

# bass_json <key> <value> ...: print one JSON object. true/false/null and
# JSON numbers are emitted raw; everything else is a quoted, escaped string.
# A key ending in ":str" (for example "code:str") forces its value to be a
# quoted string, even if it looks like a number or true/false/null; use it for
# identifiers such as hex codes and version strings.
bass_json() {
  local out="{" first=1 k v force
  if (($# % 2)); then
    bass_die 2 "bass_json: odd number of arguments"
  fi
  while (($# >= 2)); do
    k="$1"
    v="$2"
    shift 2
    force=0
    if [[ "$k" == *:str ]]; then
      force=1
      k="${k%:str}"
    fi
    ((first)) || out+=","
    first=0
    out+="$(_bass_json_str "$k"):"
    if ((!force)) && { [[ "$v" =~ ^(true|false|null)$ ]] ||
      [[ "$v" =~ ^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][-+]?[0-9]+)?$ ]]; }; then
      out+="$v"
    else
      out+="$(_bass_json_str "$v")"
    fi
  done
  printf '%s}\n' "$out"
}

# bass_osd <icon> <text>: Plasma's on-screen display (the volume/brightness
# popup), via plasmashell's org.kde.osdService.showText(icon, text) (Plasma 6
# shell/osd.cpp). qdbus6, else Qt 5's qdbus. A silent no-op, always exit 0,
# without either tool or without plasmashell on the session bus. Steam's
# overlay and runtime libraries are kept out of qdbus; it can never hang.
bass_osd() {
  local q
  for q in qdbus6 qdbus; do
    command -v "$q" >/dev/null 2>&1 || continue
    env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 5 "$q" org.kde.plasmashell /org/kde/osdService \
      org.kde.osdService.showText "$1" "$2" </dev/null >/dev/null 2>&1
    return 0
  done
  return 0
}

# bass_root <action> [args]: run a privileged action through polkit.
bass_root() {
  "${BASS_PKEXEC:-pkexec}" /usr/lib/bass/bass-root "$@"
}

# State lives in /run/bass, which is root-owned (tmpfiles.d). The user-side
# bass only reads it; bass_state_set is for use inside bass-root actions.
_bass_state_name() {
  [[ "$1" =~ ^[a-z0-9-]+$ ]] || bass_die 2 "invalid state name: $1"
}

# bass_state_get <name>: print state value (empty if unset); always succeeds.
bass_state_get() {
  local f
  _bass_state_name "$1"
  f="$(bass_path /run/bass)/$1"
  if [[ -f "$f" ]]; then
    cat "$f"
  fi
  return 0
}

# bass_state_set <name> <value>  (call only from bass-root actions)
bass_state_set() {
  local d
  _bass_state_name "$1"
  d="$(bass_path /run/bass)"
  mkdir -p "$d" && printf '%s\n' "$2" >"$d/$1"
}

# _bass_conf_file: path of bass.conf ($XDG_CONFIG_HOME or ~/.config).
_bass_conf_file() {
  bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/bass/bass.conf"
}

# bass_conf_get <key>: read KEY=value from bass.conf.
bass_conf_get() {
  local f line
  f="$(_bass_conf_file)"
  [[ -f "$f" ]] || return 0
  while IFS= read -r line; do
    if [[ "$line" == "$1="* ]]; then
      printf '%s\n' "${line#*=}"
    fi
  done <"$f"
  return 0
}

# bass_conf_choice <KEY> <default> <allowed>...: the last value of KEY in
# bass.conf that is one of the allowed ones; the default if there is none.
bass_conf_choice() {
  local key="$1" v a out="$2"
  shift 2
  while IFS= read -r v; do
    for a in "$@"; do
      [[ "$v" == "$a" ]] && { out="$v"; break; }
    done
  done < <(bass_conf_get "$key")
  printf '%s\n' "$out"
}

# bass_conf_set <key> <value>: set KEY=value in bass.conf, replacing any
# existing KEY lines and keeping all other lines.
bass_conf_set() {
  local f tmp line
  [[ "$1" =~ ^[A-Z][A-Z0-9_]*$ ]] || bass_die 2 "invalid config key: $1"
  f="$(_bass_conf_file)"
  mkdir -p "$(dirname "$f")" || return 1
  tmp="$f.tmp.$$"
  {
    if [[ -f "$f" ]]; then
      while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" == "$1="* ]] || printf '%s\n' "$line"
      done <"$f"
    fi
    printf '%s=%s\n' "$1" "$2"
  } >"$tmp" && mv "$tmp" "$f"
}

# bass_efivar_flag <Name>: print 1 or 0 for a one-byte EFI global variable
# (SecureBoot, SetupMode), read from efivars (4 attribute bytes + 1 data byte);
# prints nothing if the variable is missing or unreadable. Needs no tools or
# privileges, unlike `sbctl status`.
bass_efivar_flag() {
  local f b
  f="$(bass_path "/sys/firmware/efi/efivars/$1-8be4df61-93ca-11d2-aa0d-00e098032b8c")"
  [[ -r "$f" && "$(stat -c %s "$f" 2>/dev/null)" == 5 ]] || return 0
  b="$(tail -c1 "$f" | od -An -tu1 | tr -d ' ')"
  [[ "$b" == 0 || "$b" == 1 ]] && printf '%s\n' "$b"
  return 0
}
