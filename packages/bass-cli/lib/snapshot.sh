#!/usr/bin/env bash
# bass snapshot list|create|restore - the undo button.
# shellcheck shell=bash
#
# Design (spec: "Undo button"):
#  - snap-pac takes a pre and post snapshot around every pacman transaction;
#    limine-snapper-sync turns each snapshot into a boot-menu entry together
#    with its own kernel; bass-settings' zz-bass-sbctl-sign.hook re-signs.
#  - list: read-only, runs as the user (snapper config root allows group
#    wheel via ALLOW_GROUPS). `snapper --jsonout -c root list` prints
#    {"root":[{"number":N,"date":"YYYY-MM-DD HH:MM:SS","description":...},...]}.
#    Snapshot 0 is the live "current" system, never a restore target, so it
#    is dropped.
#  - create / restore need root: bass_root snapshot-create / snapshot-restore.
#  - restore does NOT reboot; it tells the user to.

_snapshot_need_snapper() {
  command -v snapper >/dev/null 2>&1 || bass_die 3 "snapper is not installed"
}

# _snapshot_list_json: print {"snapshots":[{id,date,description},...]}.
_snapshot_list_json() {
  local raw
  _snapshot_need_snapper
  raw="$(snapper --jsonout -c root list)" || bass_die 1 "snapper list failed"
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
  bass_root snapshot-restore "$id" || bass_die 1 "could not restore snapshot $id"
  echo "Snapshot $id will be used on the next boot. Please reboot to finish the undo."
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
