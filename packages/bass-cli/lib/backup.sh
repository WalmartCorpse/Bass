#!/usr/bin/env bash
# bass backup set <path> | run | status [--json] - restic backups.
# shellcheck shell=bash
#
#  set <path>  path must be an existing directory (else exit 2). The repo is
#              <path>/bass-backup; BACKUP_REPO=<repo> goes into bass.conf
#              ($XDG_CONFIG_HOME or ~/.config, /bass/bass.conf). The restic
#              password is 32 random bytes (base64), stored with secret-tool
#              (service bass-backup) and shown ONCE: losing it loses the
#              backups. An existing keyring password is reused; an existing
#              repo is never re-initialised.
#  run         Exit 0 in every non-error case:
#                not configured          -> says so, nothing else
#                Bass Boost on           -> skips, retries in 1 hour
#                destination missing     -> "destination not available",
#                                           last success untouched
#              Otherwise `restic backup $HOME` with the excludes file, record
#              the time (state/bass/backup-last-success), then
#              `restic forget --keep-weekly 8 --keep-monthly 6 --prune`.
#              A failed backup exits 1 and records nothing.
#  status      {"configured","available","last_success","days_since","warn"};
#              always exit 0. warn: unconfigured, never succeeded, or
#              days_since > 14.
#  Notifications (notify-send): only the stale warning (days_since > 14, at
#  most once a day, never when unconfigured) and "Backup complete" after a
#  successful run that followed such a warning.

_BACKUP_WARN_DAYS=14
_BACKUP_EXCLUDES=/usr/share/bass/backup-excludes.txt
_BACKUP_SECRET_CMD="secret-tool lookup service bass-backup"

_backup_conf_file() {
  bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/bass/bass.conf"
}
_backup_state_dir() {
  bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass"
}

# _backup_repo: print BACKUP_REPO from bass.conf (empty when unconfigured)
_backup_repo() {
  local f line repo=""
  f="$(_backup_conf_file)"
  if [[ -f "$f" ]]; then
    while IFS= read -r line; do
      [[ "$line" == BACKUP_REPO=* ]] && repo="${line#BACKUP_REPO=}"
    done <"$f"
  fi
  printf '%s\n' "$repo"
}

_backup_repo_exists() { [[ -f "$(bass_path "$1")/config" ]]; }

# _backup_last: print the last success ISO timestamp, empty if none or invalid
_backup_last() {
  local f ts
  f="$(_backup_state_dir)/backup-last-success"
  [[ -f "$f" ]] || return 0
  ts="$(head -n1 "$f")"
  [[ "$ts" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$ ]] || return 0
  date -d "$ts" +%s >/dev/null 2>&1 && printf '%s\n' "$ts"
  return 0
}

# _backup_days <iso>: whole days since, never negative
_backup_days() {
  local t0 now d
  t0="$(date -d "$1" +%s)"
  now="$(date +%s)"
  d=$(((now - t0) / 86400))
  ((d < 0)) && d=0
  echo "$d"
}

_backup_notify() { # <title> <body>
  notify-send --app-name=Bass --icon=drive-harddisk "$1" "$2" >/dev/null 2>&1 || true
}

# _backup_warn_notify <days>: stale warning, at most once a day
_backup_warn_notify() {
  local days="$1" f today
  [[ "$days" =~ ^[0-9]+$ ]] && ((days > _BACKUP_WARN_DAYS)) || return 0
  f="$(_backup_state_dir)/backup-last-notify"
  today="$(date +%F)"
  [[ -f "$f" && "$(head -n1 "$f")" == "$today" ]] && return 0
  mkdir -p "$(_backup_state_dir)" && printf '%s\n' "$today" >"$f"
  _backup_notify "Backup overdue" "The last successful backup was $days days ago. Plug in the backup drive; the next weekly run will use it."
}

_backup_set() {
  local path="${1:-}" repo conf tmp line pw="" shown=0
  [[ -n "$path" ]] || bass_die 2 "usage: bass backup set <path>"
  path="${path%/}"
  [[ "$path" == /* ]] || bass_die 2 "path must be absolute: $path"
  [[ -d "$(bass_path "$path")" ]] || bass_die 2 "not a directory: $path"
  repo="$path/bass-backup"

  pw="$(secret-tool lookup service bass-backup 2>/dev/null || true)"
  if _backup_repo_exists "$repo"; then
    [[ -n "$pw" ]] || bass_die 1 "a backup repository already exists at $repo but its password is not in the keyring; store it with: secret-tool store --label='Bass backup' service bass-backup"
  else
    if [[ -z "$pw" ]]; then
      pw="$(head -c32 /dev/urandom | base64 -w0)"
      printf '%s' "$pw" | secret-tool store --label="Bass backup" service bass-backup ||
        bass_die 1 "could not store the backup password in the keyring"
      shown=1
    fi
    RESTIC_PASSWORD_COMMAND="$_BACKUP_SECRET_CMD" restic -r "$repo" init ||
      bass_die 1 "could not create the backup repository at $repo"
  fi

  conf="$(_backup_conf_file)"
  mkdir -p "$(dirname "$conf")"
  tmp="$conf.tmp.$$"
  {
    if [[ -f "$conf" ]]; then
      while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" == BACKUP_REPO=* ]] || printf '%s\n' "$line"
      done <"$conf"
    fi
    printf 'BACKUP_REPO=%s\n' "$repo"
  } >"$tmp" && mv "$tmp" "$conf"

  echo "Backups will go to $repo"
  if ((shown)); then
    echo
    echo "Backup password (shown only this once):"
    echo
    echo "    $pw"
    echo
    echo "Write it down and keep it somewhere safe, away from this PC."
    echo "If you lose it, the backups cannot be opened."
  else
    echo "Using the backup password already stored in the keyring."
  fi
}

_backup_run() {
  local repo days_before="" last now_iso rc=0
  repo="$(_backup_repo)"
  if [[ -z "$repo" ]]; then
    echo "backups are not configured; run: bass backup set <path>"
    return 0
  fi
  if bass_boost_is_on; then
    echo "Bass Boost is on; backup skipped, retrying in 1 hour"
    systemd-run --user --on-active=1h bass backup run >/dev/null 2>&1 || true
    return 0
  fi
  last="$(_backup_last)"
  [[ -n "$last" ]] && days_before="$(_backup_days "$last")"
  if ! _backup_repo_exists "$repo"; then
    echo "destination not available ($repo)"
    _backup_warn_notify "$days_before"
    return 0
  fi
  [[ -f "$(bass_path "$_BACKUP_EXCLUDES")" ]] ||
    bass_die 1 "missing $_BACKUP_EXCLUDES; refusing to back up without the exclude list"

  export RESTIC_PASSWORD_COMMAND="$_BACKUP_SECRET_CMD"
  restic -r "$repo" backup --exclude-file "$_BACKUP_EXCLUDES" "$HOME" || rc=$?
  if ((rc == 3)); then
    echo "bass backup: some files could not be read; the snapshot was still saved" >&2
  elif ((rc != 0)); then
    bass_die 1 "restic backup failed (exit $rc); last success unchanged"
  fi

  now_iso="$(date +%Y-%m-%dT%H:%M:%S)"
  mkdir -p "$(_backup_state_dir)"
  printf '%s\n' "$now_iso" >"$(_backup_state_dir)/backup-last-success"
  restic -r "$repo" forget --keep-weekly 8 --keep-monthly 6 --prune ||
    echo "bass backup: cleaning up old snapshots failed; the new backup is fine" >&2
  echo "Backup complete"
  if [[ "$days_before" =~ ^[0-9]+$ ]] && ((days_before > _BACKUP_WARN_DAYS)); then
    _backup_notify "Backup complete" "Your files are backed up again."
  fi
  return 0
}

_backup_status() {
  local json="$1" repo configured=false available=false last days="" warn=true
  repo="$(_backup_repo)"
  [[ -n "$repo" ]] && configured=true
  [[ "$configured" == true ]] && _backup_repo_exists "$repo" && available=true
  last="$(_backup_last)"
  if [[ -n "$last" ]]; then
    days="$(_backup_days "$last")"
    ((days > _BACKUP_WARN_DAYS)) || warn=false
  fi
  [[ "$configured" == true ]] || warn=true
  if ((json)); then
    bass_json configured "$configured" available "$available" \
      last_success "${last:-null}" days_since "${days:-null}" warn "$warn"
  else
    if [[ "$configured" != true ]]; then
      echo "Backups: not configured (run: bass backup set <path>)"
      return 0
    fi
    printf 'Repository:   %s (%s)\n' "$repo" "$([[ "$available" == true ]] && echo available || echo "destination not available")"
    if [[ -n "$last" ]]; then
      printf 'Last success: %s (%s days ago)\n' "$last" "$days"
    else
      echo "Last success: never"
    fi
    [[ "$warn" == true ]] && echo "Warning: no backup in the last $_BACKUP_WARN_DAYS days"
  fi
  return 0
}

bass_backup_main() {
  local action="" json=0 a rest=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) if [[ -z "$action" ]]; then action="$a"; else rest+=("$a"); fi ;;
    esac
  done
  # shellcheck disable=SC1091
  . "${BASS_LIB:-/usr/lib/bass}/boost.sh"
  case "$action" in
    set) _backup_set "${rest[@]}" ;;
    run) _backup_run ;;
    status) _backup_status "$json" ;;
    *)
      echo "Usage: bass backup set <path> | run | status [--json]" >&2
      return 2
      ;;
  esac
}
