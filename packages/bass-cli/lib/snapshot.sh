#!/usr/bin/env bash
# bass snapshot list|create|restore - the undo button.
# shellcheck shell=bash
#
# Design (spec: "Undo button"):
#  - snap-pac takes a pre and post snapshot around every pacman transaction;
#    limine-snapper-sync turns each snapshot into a boot-menu entry together
#    with its own kernel. Kernels are hash-verified by Limine (BLAKE2 in
#    limine.conf), not sbctl-signed, so no re-sign hook is involved.
#  - list: read-only, runs as the user (snapper config root allows group
#    wheel via ALLOW_GROUPS). `snapper --jsonout -c root list` prints
#    {"root":[{"number":N,"date":"YYYY-MM-DD HH:MM:SS","description":...},...]}.
#    Snapshot 0 is the live "current" system, never a restore target, so it
#    is dropped.
#  - create needs root: bass_root snapshot-create.
#  - restore: there is deliberately NO privileged restore action. `snapper
#    rollback` only changes the Btrfs default subvolume, which does nothing
#    here: Limine boots with explicit rootflags=subvol=@, and kernels live
#    outside Btrfs so they would not roll back either. The tool that restores
#    both the snapshot and its matching kernels is limine-snapper-restore
#    (limine-snapper-sync; per CachyOS maintainer, discuss.cachyos.org/t/
#    restoring-everything-including-kernels-from-last-working-snapshot/9727).
#    Its documentation (linuxcommandlibrary.com/man/limine-snapper-sync, the
#    CachyOS forum threads) shows only the bare, argument-less, interactive
#    form, run after booting into the chosen snapshot; no non-interactive
#    snapshot-id mode is documented. So `bass snapshot restore <id>` validates
#    the id and prints instructions; it does not claim to have restored.
#  - Secure Boot with Limine: sbctl signs the Limine EFI binary and Limine's
#    config hash is enrolled; kernels (snapshot kernels too) are verified by
#    BLAKE2 hashes in limine.conf, not sbctl signatures. That is Task 6, not
#    handled here.

_snapshot_need_snapper() {
  command -v snapper >/dev/null 2>&1 || bass_die 3 "snapper is not installed"
}

# _snapshot_list_json: print {"snapshots":[{id,date,description},...]}.
_snapshot_list_json() {
  local raw
  _snapshot_need_snapper
  # BASS_SNAPPER_NODBUS=1 (set by bass-bootreport, which runs as root with no
  # D-Bus in emergency mode) makes snapper talk to Btrfs directly.
  local -a opts=()
  [[ -n "${BASS_SNAPPER_NODBUS:-}" ]] && opts=(--no-dbus)
  raw="$(timeout 30 snapper "${opts[@]}" --jsonout -c root list)" || bass_die 1 "snapper list failed"
  jq -c '{snapshots: [ (.root // [])[] | select(.number != 0)
    | {id: .number, date: (.date | sub(" "; "T")), description: (.description // "")} ]}' \
    <<<"$raw" || bass_die 1 "could not parse snapper output"
}

_snapshot_list() {
  local json="$1" out
  out="$(_snapshot_list_json)" || return $?
  if ((json)); then
    printf '%s\n' "$out"
  else
    jq -r '.snapshots[] | "\(.id)\t\(.date)\t\(.description)"' <<<"$out"
  fi
}

_snapshot_restore() {
  local id="${1:-}" out
  # Numeric, no leading zero, not 0; then it must exist in the list.
  [[ "$id" =~ ^[1-9][0-9]*$ ]] || bass_die 2 "snapshot id must be a positive number"
  out="$(_snapshot_list_json)" || return $?
  jq -e --argjson id "$id" '.snapshots | any(.id == $id)' <<<"$out" >/dev/null ||
    bass_die 2 "no such snapshot: $id"
  cat <<MSG
To go back to snapshot $id:
  1. Reboot (this command does not reboot for you).
  2. In the boot menu, pick the entry for snapshot $id.
  3. Once booted, run limine-snapper-restore (or accept the "Restore this
     snapshot now" prompt) and follow it. That restores the snapshot and its
     matching kernel.
MSG
}

_snapshot_create() {
  if (($# < 1)) || [[ -z "$*" ]]; then
    bass_die 2 "usage: bass snapshot create \"<description>\""
  fi
  bass_root snapshot-create "$*" || bass_die 1 "could not create snapshot"
  echo "Snapshot created."
}

bass_snapshot_main() {
  local action="" json=0 a rest=()
  for a in "$@"; do
    if [[ "$a" == "--json" ]]; then
      json=1
    elif [[ -z "$action" ]]; then
      action="$a"
    else
      rest+=("$a")
    fi
  done
  case "$action" in
    list) _snapshot_list "$json" ;;
    create) _snapshot_create "${rest[@]}" ;;
    restore) _snapshot_restore "${rest[0]:-}" ;;
    *)
      echo "Usage: bass snapshot list [--json] | create \"<description>\" | restore <id>" >&2
      return 2
      ;;
  esac
}
