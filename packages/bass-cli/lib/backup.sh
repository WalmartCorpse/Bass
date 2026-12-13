#!/usr/bin/env bash
# bass backup set <path> | run | status [--json] - restic backups.
# shellcheck shell=bash
#
#  set <path>  path must be an existing directory (else exit 2). The repo is
#              <path>/bass-backup; a path inside $HOME is refused (exit 2).
#              BACKUP_REPO=<repo> goes into bass.conf. The restic password is
#              32 random bytes (base64), stored with secret-tool (service
#              bass-backup) and shown BEFORE `restic init`; a marker in the
#              state dir makes every retry show it again until init succeeds.
#              Losing it loses the backups. An existing keyring password is
#              reused (never overwritten, also not on a secret-tool error);
#              an existing repo is never re-initialised. Records
#              backup-configured-at in the state dir.
#  run         Exit 0 in every non-error case:
#                not configured          -> says so, nothing else
#                Bass Boost on           -> skips, retries in 1 hour
#                destination missing     -> "destination not available",
#                                           last success untouched
#                keyring locked/empty    -> "backup password not available",
#                                           retries in 1 hour
#              Otherwise `restic backup $HOME` with the excludes file, record
#              the time (state/bass/backup-last-success), then
#              `restic forget --keep-weekly 8 --keep-monthly 6 --prune`.
#              A failed backup exits 1 and records nothing.
#  status      {"configured","available","last_success","days_since","warn"};
#              always exit 0. warn: unconfigured, never succeeded, or
#              days_since > 14.
#  Notifications (notify-send): only the stale warning and "Backup complete" after a
#  successful run that followed such a warning.
#  The stale warning fires on every run that does not end in a successful
#  backup (skip, missing destination or password, failure), at most once a
#  day, never when unconfigured. Staleness counts from the last success, or
#  from `set` when there has been none.

_BACKUP_WARN_DAYS=14
_BACKUP_EXCLUDES=/usr/share/bass/backup-excludes.txt
_BACKUP_SECRET_CMD="secret-tool lookup service bass-backup"

_backup_state_dir() {
  bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass"
}

# _backup_repo: print BACKUP_REPO from bass.conf (empty when unconfigured)
_backup_repo() { bass_conf_get BACKUP_REPO | tail -n1; }

_backup_repo_exists() { [[ -f "$(bass_path "$1")/config" ]]; }

# _backup_stamp <state-file>: print the ISO timestamp in it, empty if none/invalid
_backup_stamp() {
  local f ts
  f="$(_backup_state_dir)/$1"
  [[ -f "$f" ]] || return 0
  ts="$(head -n1 "$f")"
  [[ "$ts" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$ ]] || return 0
  date -d "$ts" +%s >/dev/null 2>&1 && printf '%s\n' "$ts"
  return 0
}

_backup_last() { _backup_stamp backup-last-success; }

# _backup_days <iso>: whole days since, never negative
_backup_days() {
  local t0 now d
  t0="$(date -d "$1" +%s)"
  now="$(date +%s)"
  d=$(((now - t0) / 86400))
  ((d < 0)) && d=0
  echo "$d"
}

# _backup_stale_days: days since the last success, or since `set` when there
# has been none; empty when neither is known
_backup_stale_days() {
  local t
  t="$(_backup_last)"
  [[ -n "$t" ]] || t="$(_backup_stamp backup-configured-at)"
  [[ -n "$t" ]] && _backup_days "$t"
  return 0
}

_backup_notify() { # <title> <body>
  notify-send --app-name=Bass --icon=drive-harddisk "$1" "$2" >/dev/null 2>&1 || true
}

# _backup_warn: stale warning for a run that did not back up; at most once a
# day, and only when configured (callers are past the unconfigured check)
_backup_warn() {
  local days f today
  days="$(_backup_stale_days)"
  [[ "$days" =~ ^[0-9]+$ ]] && ((days > _BACKUP_WARN_DAYS)) || return 0
  f="$(_backup_state_dir)/backup-last-notify"
  today="$(date +%F)"
  [[ -f "$f" && "$(head -n1 "$f")" == "$today" ]] && return 0
  mkdir -p "$(_backup_state_dir)" && printf '%s\n' "$today" >"$f"
  _backup_notify "Backup overdue" "No successful backup for $days days. Plug in the backup drive and unlock your keyring; the next weekly run will use them."
}

# _backup_secret: look up the restic password into _BACKUP_PW.
# Returns 0 found, 1 no entry, 2 secret-tool error (locked/no keyring service).
_backup_secret() {
  local errf rc=0
  _BACKUP_PW=""
  errf="$(mktemp)" || return 2
  _BACKUP_PW="$(secret-tool lookup service bass-backup 2>"$errf")" || rc=$?
  if ((rc != 0)); then
    if [[ -s "$errf" ]]; then rc=2; else rc=1; fi
    rm -f "$errf"
    _BACKUP_PW=""
    return "$rc"
  fi
  rm -f "$errf"
  [[ -n "$_BACKUP_PW" ]] || return 1
  return 0
}

_backup_set() {
  local path="${1:-}" repo marker pw found=0 rc=0 show=0
  [[ -n "$path" ]] || bass_die 2 "usage: bass backup set <path>"
  path="${path%/}"
  [[ "$path" == /* ]] || bass_die 2 "path must be absolute: $path"
  [[ -d "$(bass_path "$path")" ]] || bass_die 2 "not a directory: $path"
  if [[ "$path" == "$HOME" || "$path" == "$HOME"/* ]]; then
    bass_die 2 "the backup destination must be on a separate drive, not inside your home folder: $path"
  fi
  repo="$path/bass-backup"
  marker="$(_backup_state_dir)/backup-password-unacknowledged"

  _backup_secret || rc=$?
  case "$rc" in
    0) found=1 ;;
    1) ;;
    *) bass_die 1 "could not read the keyring (is it unlocked?); nothing was changed" ;;
  esac
  pw="$_BACKUP_PW"

  if _backup_repo_exists "$repo"; then
    ((found)) || bass_die 1 "a backup repository already exists at $repo but its password is not in the keyring; store it with: secret-tool store --label='Bass backup' service bass-backup"
  else
    if ((!found)); then
      pw="$(head -c32 /dev/urandom | base64 -w0)"
      printf '%s' "$pw" | secret-tool store --label="Bass backup" service bass-backup ||
        bass_die 1 "could not store the backup password in the keyring"
      mkdir -p "$(dirname "$marker")" && : >"$marker"
    fi
  fi
  [[ -f "$marker" ]] && show=1

  if ((show)); then
    echo "Backup password (write it down NOW, before anything else happens):"
    echo
    echo "    $pw"
    echo
    echo "Keep it somewhere safe, away from this PC. If you lose it, the backups"
    echo "cannot be opened."
    echo
  fi
  if ! _backup_repo_exists "$repo"; then
    RESTIC_PASSWORD_COMMAND="$_BACKUP_SECRET_CMD" restic -r "$repo" init ||
      bass_die 1 "could not create the backup repository at $repo; run the same command again (the password above stays valid)"
  fi
  rm -f "$marker"

  bass_conf_set BACKUP_REPO "$repo"
  mkdir -p "$(_backup_state_dir)"
  date +%Y-%m-%dT%H:%M:%S >"$(_backup_state_dir)/backup-configured-at"
  echo "Backups will go to $repo"
  ((show)) || echo "Using the backup password already stored in the keyring."
}

_backup_run() {
  local repo stale_before rc=0 pwrc=0
  repo="$(_backup_repo)"
  if [[ -z "$repo" ]]; then
    echo "backups are not configured; run: bass backup set <path>"
    return 0
  fi
  stale_before="$(_backup_stale_days)"
  if bass_boost_is_on; then
    echo "Bass Boost is on; backup skipped, retrying in 1 hour"
    systemd-run --user --on-active=1h bass backup run >/dev/null 2>&1 || true
    _backup_warn
    return 0
  fi
  if ! _backup_repo_exists "$repo"; then
    echo "destination not available ($repo)"
    _backup_warn
    return 0
  fi
  _backup_secret || pwrc=$?
  if ((pwrc != 0)); then
    echo "backup password not available (is the keyring unlocked?); retrying in 1 hour"
    systemd-run --user --on-active=1h bass backup run >/dev/null 2>&1 || true
    _backup_warn
    return 0
  fi
  if [[ ! -f "$(bass_path "$_BACKUP_EXCLUDES")" ]]; then
    _backup_warn
    bass_die 1 "missing $_BACKUP_EXCLUDES; refusing to back up without the exclude list"
  fi

  export RESTIC_PASSWORD_COMMAND="$_BACKUP_SECRET_CMD"
  restic -r "$repo" backup --exclude-file "$_BACKUP_EXCLUDES" "$HOME" || rc=$?
  if ((rc == 3)); then
    echo "bass backup: some files could not be read; the snapshot was still saved" >&2
  elif ((rc != 0)); then
    _backup_warn
    bass_die 1 "restic backup failed (exit $rc); last success unchanged"
  fi

  mkdir -p "$(_backup_state_dir)"
  date +%Y-%m-%dT%H:%M:%S >"$(_backup_state_dir)/backup-last-success"
  restic -r "$repo" forget --keep-weekly 8 --keep-monthly 6 --prune ||
    echo "bass backup: cleaning up old snapshots failed; the new backup is fine" >&2
  echo "Backup complete"
  if [[ "$stale_before" =~ ^[0-9]+$ ]] && ((stale_before > _BACKUP_WARN_DAYS)); then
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
