#!/usr/bin/env bash
# bass security status|secureboot-setup - the security set.
# shellcheck shell=bash
#
# status: read-only, runs as the user. Every check degrades to false when its
# tool is missing; status never fails (exit 0).
#   firewall    firewall-cmd --state prints "running"
#   secureboot  EFI variable SecureBoot (efivars, last byte; no tools needed)
#   setup_mode  EFI variable SetupMode
#   encryption  the device under / (findmnt) has a LUKS "crypt" layer (lsblk -s)
#   apparmor    /sys/module/apparmor/parameters/enabled is Y
#
# secureboot-setup (Secure Boot on Limine; sources in bass-root):
#  user side: checks only (sbctl present, booted with UEFI, firmware in Setup
#  Mode) so the owner gets a plain message before any password prompt; the
#  privileged steps run in bass-root, which re-checks Setup Mode itself.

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
  local src
  if ! command -v findmnt >/dev/null 2>&1 || ! command -v lsblk >/dev/null 2>&1; then
    echo false
    return 0
  fi
  src="$(findmnt -nvo SOURCE / 2>/dev/null)" || { echo false; return 0; }
  src="${src%%\[*}" # btrfs reports /dev/mapper/x[/@]
  [[ -n "$src" ]] || { echo false; return 0; }
  # lsblk -s lists the device and everything beneath it (LVM on LUKS too)
  if lsblk -nso TYPE "$src" 2>/dev/null | grep -qx crypt; then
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

_security_flag_bool() {
  [[ "$(bass_efivar_flag "$1")" == 1 ]] && echo true || echo false
}

_security_status() {
  local json="$1" fw se sm enc aa
  fw="$(_security_firewall)"
  se="$(_security_flag_bool SecureBoot)"
  sm="$(_security_flag_bool SetupMode)"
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
  local rc=0
  command -v sbctl >/dev/null 2>&1 || bass_die 3 "sbctl is not installed"
  [[ -d "$(bass_path /sys/firmware/efi)" ]] ||
    bass_die 3 "this computer did not start in UEFI mode, so Secure Boot cannot be set up"
  # Setup Mode is off once the keys are enrolled; a marker from an earlier,
  # unfinished run lets the owner resume without clearing the keys again.
  if [[ "$(bass_efivar_flag SetupMode)" != 1 &&
    ! -f "$(bass_path /var/lib/bass/secureboot-keys-enrolled)" ]]; then
    bass_die 3 "the firmware is not in Setup Mode. Restart into the firmware settings, clear the Secure Boot keys (Custom mode), start Bass again, then retry."
  fi
  bass_root secureboot-setup || rc=$?
  case "$rc" in
    0) ;;
    3) bass_die 3 "the firmware is not in Setup Mode. Restart into the firmware settings, clear the Secure Boot keys (Custom mode), start Bass again, then retry." ;;
    *) bass_die 1 "Secure Boot setup did not finish. Do NOT turn Secure Boot on yet. Run this command again after fixing the problem above." ;;
  esac
  echo "Secure Boot is ready: the keys are enrolled and the boot files are signed. Restart into the firmware settings and turn Secure Boot on."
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
