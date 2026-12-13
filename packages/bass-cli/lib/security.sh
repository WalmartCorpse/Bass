#!/usr/bin/env bash
# bass security status|secureboot-setup - the security set.
# shellcheck shell=bash
#
# status: read-only, runs as the user. Every check degrades to false when its
# tool is missing; status never fails (exit 0).
#   firewall    firewall-cmd --state prints "running"
#   secureboot  sbctl status --json: .secure_boot
#   setup_mode  sbctl status --json: .setup_mode
#   encryption  lsblk shows a LUKS ("crypt") device mounted at /
#   apparmor    /sys/module/apparmor/parameters/enabled is Y
#
# secureboot-setup (Secure Boot on Limine; sources in bass-root):
#  user side: checks only (sbctl present, booted with UEFI, firmware in Setup
#  Mode) so the owner gets a plain message before any password prompt; the
#  privileged steps run in bass-root, which re-checks Setup Mode itself.

# _security_sbctl_json: print `sbctl status --json`, empty if unavailable.
_security_sbctl_json() {
  command -v sbctl >/dev/null 2>&1 || return 0
  command -v jq >/dev/null 2>&1 || return 0
  sbctl status --json 2>/dev/null || true
}

# _security_sb_field <json> <field>: print true/false (false when unknown).
_security_sb_field() {
  local v
  [[ -n "$1" ]] || { echo false; return 0; }
  v="$(jq -r --arg f "$2" '.[$f] // false | tostring' <<<"$1" 2>/dev/null)" || v=false
  [[ "$v" == true ]] && echo true || echo false
}

_security_firewall() {
  local out
  command -v firewall-cmd >/dev/null 2>&1 || { echo false; return 0; }
  if out="$(firewall-cmd --state 2>/dev/null)" && [[ "$out" == running ]]; then
    echo true
  else
    echo false
  fi
}

_security_encryption() {
  command -v lsblk >/dev/null 2>&1 || { echo false; return 0; }
  # lines: "<type> <mountpoint> [<mountpoint>...]"; any crypt device with / mounted
  if lsblk -rno TYPE,MOUNTPOINTS 2>/dev/null |
    awk '$1 == "crypt" { for (i = 2; i <= NF; i++) if ($i == "/") found = 1 } END { exit !found }'; then
    echo true
  else
    echo false
  fi
}

_security_apparmor() {
  local f
  f="$(bass_path /sys/module/apparmor/parameters/enabled)"
  if [[ -r "$f" && "$(<"$f")" == Y ]]; then echo true; else echo false; fi
}

_security_status() {
  local json="$1" sb fw se sm enc aa
  sb="$(_security_sbctl_json)"
  fw="$(_security_firewall)"
  se="$(_security_sb_field "$sb" secure_boot)"
  sm="$(_security_sb_field "$sb" setup_mode)"
  enc="$(_security_encryption)"
  aa="$(_security_apparmor)"
  if ((json)); then
    bass_json firewall "$fw" secureboot "$se" setup_mode "$sm" encryption "$enc" apparmor "$aa"
  else
    printf 'Firewall:    %s\nSecure Boot: %s\nSetup Mode:  %s\nEncryption:  %s\nAppArmor:    %s\n' \
      "$fw" "$se" "$sm" "$enc" "$aa"
  fi
}

_security_secureboot_setup() {
  local sb
  command -v sbctl >/dev/null 2>&1 || bass_die 3 "sbctl is not installed"
  command -v jq >/dev/null 2>&1 || bass_die 3 "jq is not installed"
  [[ -d "$(bass_path /sys/firmware/efi)" ]] ||
    bass_die 3 "this computer did not start in UEFI mode, so Secure Boot cannot be set up"
  sb="$(_security_sbctl_json)"
  [[ "$(_security_sb_field "$sb" setup_mode)" == true ]] ||
    bass_die 3 "the firmware is not in Setup Mode. Restart into the firmware settings, clear the Secure Boot keys (Custom mode), start Bass again, then retry."
  bass_root secureboot-setup || bass_die 1 "Secure Boot setup failed"
  echo "Secure Boot keys are enrolled. Restart into the firmware settings and turn Secure Boot on."
}

bass_security_main() {
  local action="" json=0 a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    status) _security_status "$json" ;;
    secureboot-setup) _security_secureboot_setup ;;
    *)
      echo "Usage: bass security status [--json] | secureboot-setup" >&2
      return 2
      ;;
  esac
}
