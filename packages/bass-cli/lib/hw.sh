#!/usr/bin/env bash
# bass hw check [--json] - free speed the BIOS may be leaving on the table
# (spec: "XMP/EXPO + PBO check"). Reads only; Bass never changes BIOS settings.
# shellcheck shell=bash
#
#  RAM      configured speed of the installed modules (dmidecode, via
#           bass-root hw-memory). Ryzen 5000 games run noticeably faster with
#           the kit's rated XMP speed than at the JEDEC default (2133-2666).
#           low   = configured below the speed the module itself reports
#           check = 2933 MT/s or less: probably JEDEC; most gaming kits are
#                   rated 3200-3600, so check XMP in the BIOS
#           ok    = 3200 MT/s or more
#  ReBAR    Resizable BAR: on when the RTX 4070's BAR1 is larger than 256 MiB
#           (nvidia-smi -q -d MEMORY).
#  CPU      amd-pstate mode (active = fastest boost response).
# BIOS steps are for the Gigabyte B550I AORUS PRO AX (owner's board).

_hw_ram() {
  local out speed=0 conf=0 mods=0 s c line status=unknown
  out="$(bass_root hw-memory 2>/dev/null)" || out=""
  while IFS= read -r line; do
    # only the module's own "Size:" line (dmidecode 3.x also prints
    # "Volatile Size:", "Non-Volatile Size:" ...)
    [[ "$line" =~ ^[[:space:]]*Size:[[:space:]]*[0-9] ]] && mods=$((mods + 1))
    if [[ "$line" =~ ^[[:space:]]*Speed:[[:space:]]*([0-9]+)[[:space:]]*MT/s ]]; then
      s="${BASH_REMATCH[1]}"
      ((s > speed)) && speed=$s
    elif [[ "$line" =~ ^[[:space:]]*Configured\ (Memory|Clock)\ Speed:[[:space:]]*([0-9]+)[[:space:]]*MT/s ]]; then
      c="${BASH_REMATCH[2]}"
      ((conf == 0 || c < conf)) && conf=$c
    fi
  done <<<"$out"
  if ((conf > 0)); then
    if ((speed > conf)); then
      status=low
    elif ((conf <= 2933)); then
      status=check
    else
      status=ok
    fi
  fi
  printf '%s %s %s %s\n' "$status" "$conf" "$speed" "$mods"
}

_hw_rebar() {
  local out mib="" in_bar=0 line
  command -v nvidia-smi >/dev/null 2>&1 || { echo "unknown 0"; return 0; }
  out="$(nvidia-smi -q -d MEMORY 2>/dev/null)" || { echo "unknown 0"; return 0; }
  while IFS= read -r line; do
    [[ "$line" == *"BAR1 Memory Usage"* ]] && { in_bar=1; continue; }
    if ((in_bar)) && [[ "$line" =~ Total[[:space:]]*:[[:space:]]*([0-9]+)[[:space:]]*MiB ]]; then
      mib="${BASH_REMATCH[1]}"
      break
    fi
  done <<<"$out"
  if [[ -z "$mib" ]]; then echo "unknown 0"
  elif ((mib > 256)); then echo "on $mib"
  else echo "off $mib"
  fi
}

_hw_pstate() {
  local f
  f="$(bass_path /sys/devices/system/cpu/amd_pstate/status)"
  if [[ -r "$f" ]]; then cat "$f"; else echo unknown; fi
}

_hw_check() {
  local json="$1" rs conf speed mods bs mib ps
  read -r rs conf speed mods <<<"$(_hw_ram)"
  read -r bs mib <<<"$(_hw_rebar)"
  ps="$(_hw_pstate)"
  if ((json)); then
    printf '{"ram":{"status":"%s","configured_mts":%s,"rated_mts":%s,"modules":%s},"rebar":{"status":"%s","bar1_mib":%s},"amd_pstate":%s}\n' \
      "$rs" "$conf" "$speed" "$mods" "$bs" "$mib" "$(jq -Rn --arg p "$ps" '$p')"
    return 0
  fi
  case "$rs" in
    ok) echo "RAM: $conf MT/s. Good." ;;
    low | check)
      echo "RAM: running at $conf MT/s${speed:+ (module reports up to $speed MT/s)}."
      echo "  If your kit is rated faster (the sticker, e.g. 3600), turn on XMP for free speed:"
      echo "  BIOS (Del at start) > Tweaker > Extreme Memory Profile (X.M.P.) > Profile1 > F10 to save."
      echo "  If the PC then will not start, it usually resets to safe settings after a few tries (or clear CMOS)."
      ;;
    *) echo "RAM: could not read the memory speed." ;;
  esac
  case "$bs" in
    on) echo "Resizable BAR: on ($mib MiB). Good." ;;
    off)
      echo "Resizable BAR: off. Turn it on for a few % in many games:"
      echo "  BIOS > Settings > IO Ports > Above 4G Decoding: Enabled, Re-Size BAR Support: Auto (needs CSM off)."
      ;;
    *) echo "Resizable BAR: could not read it (NVIDIA driver not loaded?)." ;;
  esac
  case "$ps" in
    active) echo "CPU driver: amd-pstate active. Good." ;;
    *) echo "CPU driver: amd-pstate is '$ps' (active gives the fastest boost response)." ;;
  esac
  echo "Optional, owner-tested only: PBO + Curve Optimizer (Tweaker > Advanced CPU Settings > Precision Boost Overdrive)."
  echo "Start with all cores -10 and test stability; Bass never changes BIOS settings itself."
}

bass_hw_main() {
  local json=0 action="" a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    check) _hw_check "$json" ;;
    *) echo "Usage: bass hw check [--json]" >&2; return 2 ;;
  esac
}
