#!/usr/bin/env bash
# smoke.sh [--install] <iso> [log-dir]
# Boot test of the Bass ISO in QEMU with OVMF (UEFI) and KVM, over the serial
# console (the ISO's boot entry has console=ttyS0). Driver: qemu_serial.py.
#   (default)  live boot: login prompt within 15 min, then
#              /etc/os-release has NAME="Bass" and `bass version` = "Bass 1.4".
#   --install  best effort: replay the Calamares install onto a blank 64 GB
#              disk, reboot it, require a snapper snapshot and ntsync.
# Needs qemu-system-x86_64, qemu-img, OVMF and /dev/kvm (SMOKE_ALLOW_TCG=1
# allows slow software emulation instead). Exit 0 pass, 1 fail, 2 usage.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mode=live
if [[ "${1:-}" == --install ]]; then
  mode=install
  shift
fi
if (($# < 1 || $# > 2)); then
  echo "usage: smoke.sh [--install] <iso> [log-dir]" >&2
  exit 2
fi
iso="$1"
logdir="${2:-$PWD/smoke-logs}"

if [[ ! -f "$iso" ]]; then
  echo "smoke: ISO not found: $iso" >&2
  exit 1
fi
for c in qemu-system-x86_64 qemu-img python3; do
  command -v "$c" >/dev/null 2>&1 || { echo "smoke: $c is not installed" >&2; exit 1; }
done

# OVMF (Ubuntu, Arch, Fedora, older Debian names)
code="" vars=""
for pair in \
  /usr/share/OVMF/OVMF_CODE_4M.fd:/usr/share/OVMF/OVMF_VARS_4M.fd \
  /usr/share/edk2/x64/OVMF_CODE.4m.fd:/usr/share/edk2/x64/OVMF_VARS.4m.fd \
  /usr/share/edk2/ovmf/OVMF_CODE.fd:/usr/share/edk2/ovmf/OVMF_VARS.fd \
  /usr/share/OVMF/OVMF_CODE.fd:/usr/share/OVMF/OVMF_VARS.fd; do
  if [[ -r "${pair%%:*}" && -r "${pair#*:}" ]]; then
    code="${pair%%:*}" vars="${pair#*:}"
    break
  fi
done
[[ -n "$code" ]] || { echo "smoke: OVMF firmware not found (install ovmf / edk2-ovmf)" >&2; exit 1; }

accel=kvm
if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
  if [[ "${SMOKE_ALLOW_TCG:-0}" == 1 ]]; then
    echo "smoke: /dev/kvm not usable, using slow TCG emulation" >&2
    accel=tcg
  else
    echo "smoke: /dev/kvm is not usable (KVM is required; SMOKE_ALLOW_TCG=1 to emulate)" >&2
    exit 1
  fi
fi

mkdir -p "$logdir"
args=("$mode" --iso "$iso" --code "$code" --vars "$vars" --accel "$accel" --logdir "$logdir")
[[ "$mode" == install ]] && args+=(--replay "$here/install-replay.sh")
exec python3 -I "$here/qemu_serial.py" "${args[@]}"
