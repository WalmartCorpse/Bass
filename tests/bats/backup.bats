load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  export HOME=/home/owner
  unset XDG_CONFIG_HOME XDG_STATE_HOME
  CONF="$BASS_ROOT/home/owner/.config/bass/bass.conf"
  LAST="$BASS_ROOT/home/owner/.local/state/bass/backup-last-success"
  DEST=/mnt/backup
  REPO=/mnt/backup/bass-backup
  echo "testpassword" >"$FX/secret-tool" # keyring has the backup password
  STATE="$BASS_ROOT/home/owner/.local/state/bass"
  mkdir -p "$BASS_ROOT$DEST" "$BASS_ROOT/usr/share/bass"
  cp "$SETTINGS/backup/excludes.txt" "$BASS_ROOT/usr/share/bass/backup-excludes.txt"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

# no_secret: the keyring has no backup password yet
no_secret() { rm -f "$FX/secret-tool"; }
# configured_ago <days>: record when `set` ran
configured_ago() {
  mkdir -p "$STATE"
  date -d "$1 days ago" +%Y-%m-%dT%H:%M:%S >"$STATE/backup-configured-at"
}
notifies() { grep -c '^notify-send' "$BASS_TEST_LOG" || true; }

# configure: write bass.conf for $REPO
configure() {
  mkdir -p "$(dirname "$CONF")"
  echo "BACKUP_REPO=$REPO" >"$CONF"
}
# plug: make the repo present (restic repos have a config file)
plug() { mkdir -p "$BASS_ROOT$REPO" && : >"$BASS_ROOT$REPO/config"; }
# last_ago <days>: record a last success that many days ago
last_ago() {
  mkdir -p "$(dirname "$LAST")"
  date -d "$1 days ago" +%Y-%m-%dT%H:%M:%S >"$LAST"
}

# ---- status ----------------------------------------------------------------

@test "unconfigured status warns" {
  run "$BASS" backup status --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"configured":false,"available":false,"last_success":null,"days_since":null,"warn":true}' ]
  run "$BASS" backup status
  [ "$status" -eq 0 ]
  [[ "$output" == *"not configured"* ]]
}

@test "status json for a fresh backup" {
  configure; plug; last_ago 0
  run "$BASS" backup status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.configured == true and .available == true and .days_since == 0 and .warn == false and (.last_success | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}$"))'
}

@test "warn after 15 days, not after 14" {
  configure; plug
  last_ago 14
  run "$BASS" backup status --json
  echo "$output" | jq -e '.days_since == 14 and .warn == false'
  last_ago 15
  run "$BASS" backup status --json
  echo "$output" | jq -e '.days_since == 15 and .warn == true'
}

@test "status with drive unplugged: configured, not available, still warns after 14 days" {
  configure; last_ago 20
  run "$BASS" backup status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.configured == true and .available == false and .warn == true'
}

@test "configured but never succeeded warns with null last_success" {
  configure; plug
  run "$BASS" backup status --json
  echo "$output" | jq -e '.last_success == null and .days_since == null and .warn == true'
}

# ---- set -------------------------------------------------------------------

@test "set stores repo, password in the keyring, and inits the repo" {
  no_secret
  run "$BASS" backup set "$DEST"
  [ "$status" -eq 0 ]
  grep -qx "BACKUP_REPO=$REPO" "$CONF"
  assert_called 'secret-tool store --label=Bass backup service bass-backup'
  assert_called "restic -r $REPO init"
  grep -qx 'RESTIC_PASSWORD_COMMAND=secret-tool lookup service bass-backup' "$BASS_TEST_LOG.env"
  # the stored password is shown once and is 32 random bytes in base64
  pw="$(cat "$BASS_TEST_LOG.secret")"
  [ "${#pw}" -eq 44 ]
  [[ "$output" == *"$pw"* ]]
  [[ "$output" == *"write it down"* ]]
}

@test "set rejects a missing path and a plain file with exit 2" {
  run "$BASS" backup set /mnt/nope
  [ "$status" -eq 2 ]
  : >"$BASS_ROOT/mnt/afile"
  run "$BASS" backup set /mnt/afile
  [ "$status" -eq 2 ]
  run "$BASS" backup set
  [ "$status" -eq 2 ]
  [ ! -e "$CONF" ]
  ! grep -q '^restic' "$BASS_TEST_LOG" || false
}

@test "set keeps an existing password and repo instead of re-initialising" {
  plug
  echo "existing-password" >"$FX/secret-tool"
  run "$BASS" backup set "$DEST"
  [ "$status" -eq 0 ]
  grep -qx "BACKUP_REPO=$REPO" "$CONF"
  ! grep -q 'restic.* init' "$BASS_TEST_LOG" || false
  ! grep -q '^secret-tool store' "$BASS_TEST_LOG" || false
  [[ "$output" != *existing-password* ]]
}

@test "set refuses an existing repo whose password is not in the keyring" {
  no_secret
  plug
  run "$BASS" backup set "$DEST"
  [ "$status" -eq 1 ]
  [ ! -e "$CONF" ]
}

@test "set replaces only BACKUP_REPO in an existing bass.conf" {
  mkdir -p "$(dirname "$CONF")"
  printf 'BOOST_PAUSE=steam\nBACKUP_REPO=/old/bass-backup\n' >"$CONF"
  run "$BASS" backup set "$DEST"
  [ "$status" -eq 0 ]
  grep -qx 'BOOST_PAUSE=steam' "$CONF"
  [ "$(grep -c '^BACKUP_REPO=' "$CONF")" -eq 1 ]
  grep -qx "BACKUP_REPO=$REPO" "$CONF"
}

@test "set honours XDG_CONFIG_HOME" {
  export XDG_CONFIG_HOME=/cfg
  run "$BASS" backup set "$DEST"
  [ "$status" -eq 0 ]
  grep -qx "BACKUP_REPO=$REPO" "$BASS_ROOT/cfg/bass/bass.conf"
}

# ---- run -------------------------------------------------------------------

@test "run with destination missing exits 0, says destination not available, keeps last_success" {
  configure; last_ago 3
  before="$(cat "$LAST")"
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [[ "$output" == *"destination not available"* ]]
  [ "$(cat "$LAST")" = "$before" ]
  ! grep -q '^restic' "$BASS_TEST_LOG" || false
  ! grep -q '^notify-send' "$BASS_TEST_LOG" || false
}

@test "run unconfigured exits 0 quietly without notifying" {
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [[ "$output" == *"not configured"* ]]
  [ ! -s "$BASS_TEST_LOG" ]
}

@test "run while boost is on skips and schedules a retry in 1 hour" {
  configure; plug
  mkdir -p "$BASS_ROOT/run/bass"
  echo on >"$BASS_ROOT/run/bass/boost"
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  assert_called 'systemd-run --user --on-active=1h bass backup run'
  ! grep -q '^restic' "$BASS_TEST_LOG" || false
}

@test "run backs up home with the excludes file, records success, then prunes" {
  configure; plug; last_ago 2
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  assert_called "restic -r $REPO backup --exclude-file /usr/share/bass/backup-excludes.txt /home/owner"
  assert_called "restic -r $REPO forget --keep-weekly 8 --keep-monthly 6 --prune"
  grep -qx 'RESTIC_PASSWORD_COMMAND=secret-tool lookup service bass-backup' "$BASS_TEST_LOG.env"
  run "$BASS" backup status --json
  echo "$output" | jq -e '.days_since == 0 and .warn == false'
  ! grep -q '^notify-send' "$BASS_TEST_LOG" || false
}

@test "failed backup exits 1, keeps last_success and does not prune" {
  configure; plug; last_ago 2
  before="$(cat "$LAST")"
  echo "1 * backup *" >"$FX/restic.rc"
  run "$BASS" backup run
  [ "$status" -eq 1 ]
  [ "$(cat "$LAST")" = "$before" ]
  ! grep -q 'forget' "$BASS_TEST_LOG" || false
}

@test "restic exit 3 (some files unreadable) still counts as success" {
  configure; plug
  echo "3 * backup *" >"$FX/restic.rc"
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [ -s "$LAST" ]
  grep -q 'forget' "$BASS_TEST_LOG"
}

@test "a successful run after the 14-day warning sends one notification" {
  configure; plug; last_ago 20
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  grep -q '^notify-send .*Backup' "$BASS_TEST_LOG"
}

# ---- warning notifications -------------------------------------------------

@test "stale warning with the drive unplugged notifies once a day" {
  configure; last_ago 16
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [ "$(grep -c '^notify-send' "$BASS_TEST_LOG")" -eq 1 ]
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [ "$(grep -c '^notify-send' "$BASS_TEST_LOG")" -eq 1 ]
  # a new day allows another
  echo 2000-01-01 >"$BASS_ROOT/home/owner/.local/state/bass/backup-last-notify"
  run "$BASS" backup run
  [ "$(grep -c '^notify-send' "$BASS_TEST_LOG")" -eq 2 ]
}

@test "no warning notification at exactly 14 days" {
  configure; last_ago 14
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  ! grep -q '^notify-send' "$BASS_TEST_LOG" || false
}

# ---- usage -----------------------------------------------------------------

@test "unknown action is a usage error" {
  run "$BASS" backup frobnicate
  [ "$status" -eq 2 ]
}

# ---- static files ----------------------------------------------------------

@test "excludes Steam game installs but keeps Proton prefixes (saves)" {
  X="$SETTINGS/backup/excludes.txt"
  # generic patterns: extra Steam libraries inside $HOME are covered too
  for d in common shadercache downloading temp workshop/content; do
    grep -qxF "steamapps/$d" "$X"
  done
  grep -qxF '.cache' "$X"
  ! grep -qE 'compatdata|steamapps/?$' "$X" || false
  ! grep -qE '^steamapps/(\*|compat)' "$X" || false
}

@test "includes bass config, goxlr profiles, easyeffects presets, Shows folder" {
  X="$SETTINGS/backup/excludes.txt"
  # nothing in the exclude list may match these paths; patterns are restic
  # globs, so compare each active pattern against each important path
  for p in .config/bass .config/bass/bass.conf .local/share/goxlr-utility/profiles \
    .local/share/easyeffects/output Shows Shows/mashup.show .config/goxlr-utility; do
    while IFS= read -r pat; do
      [[ -z "$pat" || "$pat" == '#'* ]] && continue
      # a pattern excludes p if p ends with pat or lives below something matching it
      case "/$p/" in
        *"/$pat/"*) echo "pattern '$pat' excludes $p" >&2; false ;;
      esac
    done <"$X"
  done
}

@test "excludes file installs via the manifest to /usr/share/bass" {
  grep -qx 'backup/excludes.txt /usr/share/bass/backup-excludes.txt 644' "$SETTINGS/files.manifest"
}

@test "timer is weekly, persistent, randomised, and enabled by the user preset" {
  T="$SETTINGS/systemd-user/bass-backup.timer"
  grep -qx 'OnCalendar=weekly' "$T"
  grep -qx 'Persistent=true' "$T"
  grep -qx 'RandomizedDelaySec=1h' "$T"
  grep -qx 'ExecStart=/usr/bin/bass backup run' "$SETTINGS/systemd-user/bass-backup.service"
  grep -qx 'enable bass-backup.timer' "$SETTINGS/systemd/81-bass-settings-user.preset"
  grep -q 'bass-backup.timer' "$SETTINGS/bass-settings.install"
  grep -qE '^systemd-user/bass-backup\.(service|timer) /usr/lib/systemd/user/' "$SETTINGS/files.manifest"
}

@test "bass-cli depends on restic, libsecret and libnotify" {
  grep -E "^depends=" "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD" | grep -q "'restic'"
  grep -E "^depends=" "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD" | grep -q "'libsecret'"
  grep -E "^depends=" "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD" | grep -q "'libnotify'"
}

# ---- fix round 1 -----------------------------------------------------------

@test "set records when it ran" {
  run "$BASS" backup set "$DEST"
  [ "$status" -eq 0 ]
  [[ "$(cat "$STATE/backup-configured-at")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}$ ]]
}

@test "set refuses a destination inside home with exit 2" {
  mkdir -p "$BASS_ROOT/home/owner/usb"
  run "$BASS" backup set /home/owner/usb
  [ "$status" -eq 2 ]
  [[ "$output" == *"home"* ]]
  run "$BASS" backup set /home/owner
  [ "$status" -eq 2 ]
  [ ! -e "$CONF" ]
}

@test "set shows the password before init, and again on retry until init succeeds" {
  no_secret
  echo "1 *init" >"$FX/restic.rc"
  run "$BASS" backup set "$DEST"
  [ "$status" -eq 1 ]
  pw="$(cat "$BASS_TEST_LOG.secret")"
  [[ "$output" == *"$pw"* ]]
  [ -e "$STATE/backup-password-unacknowledged" ]
  [ ! -e "$CONF" ]
  # retry: the keyring now has it, init works this time
  printf '%s\n' "$pw" >"$FX/secret-tool"
  rm "$FX/restic.rc"
  run "$BASS" backup set "$DEST"
  [ "$status" -eq 0 ]
  [[ "$output" == *"$pw"* ]]
  [ ! -e "$STATE/backup-password-unacknowledged" ]
  [ "$(grep -c '^secret-tool store' "$BASS_TEST_LOG")" -eq 1 ]
  # and a third time it is not shown again
  run "$BASS" backup set "$DEST"
  [[ "$output" != *"$pw"* ]]
}

@test "set never overwrites the password when the keyring errors" {
  echo "1 lookup*" >"$FX/secret-tool.rc"
  echo "secret-tool: Cannot autolaunch D-Bus" >"$FX/secret-tool.err"
  rm "$FX/secret-tool"
  run "$BASS" backup set "$DEST"
  [ "$status" -eq 1 ]
  ! grep -q '^secret-tool store' "$BASS_TEST_LOG" || false
  ! grep -q '^restic' "$BASS_TEST_LOG" || false
  [ ! -e "$CONF" ]
}

@test "run with the keyring locked: says so, retries in 1 hour, exits 0" {
  configure; plug; last_ago 3
  : >"$FX/secret-tool"
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [[ "$output" == *"backup password not available"* ]]
  assert_called 'systemd-run --user --on-active=1h bass backup run'
  ! grep -q '^restic' "$BASS_TEST_LOG" || false
  [ "$(notifies)" -eq 0 ]
}

@test "run with a keyring error behaves the same" {
  configure; plug; last_ago 3
  echo "1 lookup*" >"$FX/secret-tool.rc"
  echo "secret-tool: locked" >"$FX/secret-tool.err"
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [[ "$output" == *"backup password not available"* ]]
  ! grep -q '^restic' "$BASS_TEST_LOG" || false
}

@test "stale warning also fires when the keyring is locked" {
  configure; plug; last_ago 20
  : >"$FX/secret-tool"
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [ "$(notifies)" -eq 1 ]
}

@test "stale warning also fires when boost skips the run" {
  configure; plug; last_ago 20
  mkdir -p "$BASS_ROOT/run/bass"; echo on >"$BASS_ROOT/run/bass/boost"
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  assert_called 'systemd-run --user --on-active=1h bass backup run'
  [ "$(notifies)" -eq 1 ]
}

@test "stale warning also fires when restic fails, once a day" {
  configure; plug; last_ago 20
  echo "1 * backup *" >"$FX/restic.rc"
  run "$BASS" backup run
  [ "$status" -eq 1 ]
  [ "$(notifies)" -eq 1 ]
  run "$BASS" backup run
  [ "$(notifies)" -eq 1 ]
}

@test "stale warning also fires when the excludes file is missing" {
  configure; plug; last_ago 20
  rm "$BASS_ROOT/usr/share/bass/backup-excludes.txt"
  run "$BASS" backup run
  [ "$status" -eq 1 ]
  [ "$(notifies)" -eq 1 ]
}

@test "never succeeded: stale 14 days after set, not before" {
  configure; configured_ago 10
  run "$BASS" backup run
  [ "$(notifies)" -eq 0 ]
  configured_ago 15
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [ "$(notifies)" -eq 1 ]
}

@test "a last success outranks the configured-at time" {
  configure; configured_ago 40; last_ago 2
  run "$BASS" backup run
  [ "$(notifies)" -eq 0 ]
}

@test "unconfigured never notifies even with old state" {
  configured_ago 40
  run "$BASS" backup run
  [ "$status" -eq 0 ]
  [ "$(notifies)" -eq 0 ]
}

@test "bass_conf_get honours XDG_CONFIG_HOME and bass_conf_set keeps other keys" {
  export XDG_CONFIG_HOME=/cfg
  mkdir -p "$BASS_ROOT/cfg/bass"
  printf 'A=1\nB=2\n' >"$BASS_ROOT/cfg/bass/bass.conf"
  run bash -c ". '$BASS_LIB/common.sh'; bass_conf_set B 3; bass_conf_set C 4; bass_conf_get B; bass_conf_get A"
  [ "$status" -eq 0 ]
  [ "$output" = $'3\n1' ]
  [ "$(cat "$BASS_ROOT/cfg/bass/bass.conf")" = $'A=1\nB=3\nC=4' ]
}
