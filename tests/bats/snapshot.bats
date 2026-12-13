load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
}
teardown() { teardown_bass_env; }

@test "list parses snapper output to JSON and drops snapshot 0" {
  run "$BASS" snapshot list --json
  [ "$status" -eq 0 ]
  assert_called "snapper --jsonout -c root list"
  [ "$(jq -c '.snapshots | map(.id)' <<<"$output")" = "[1,11,12]" ]
  [ "$(jq -r '.snapshots[2].date' <<<"$output")" = "2026-12-12T18:03:41" ]
  [ "$(jq -r '.snapshots[2].description' <<<"$output")" = "pre pacman" ]
  [ "$(jq -r '.snapshots[1].description' <<<"$output")" = 'pacman -Syu "quoted"' ]
}

@test "list human output shows id, date, description" {
  run "$BASS" snapshot list
  [ "$status" -eq 0 ]
  [[ "$output" == *"12"*"2026-12-12T18:03:41"*"pre pacman"* ]]
  [[ "$output" != *current* ]]
}

@test "list exits 3 when snapper is unavailable" {
  # PATH holds only jq: no snapper (neither the stub nor a real one).
  mkdir -p "$BASS_ROOT/bin"
  ln -s "$(command -v jq)" "$BASS_ROOT/bin/jq"
  PATH="$BASS_ROOT/bin" run "$(command -v bash)" "$BASS" snapshot list
  [ "$status" -eq 3 ]
}

@test "restore rejects unknown id with exit 2" {
  run "$BASS" snapshot restore 999
  [ "$status" -eq 2 ]
  ! grep -q 'bass-root' "$BASS_TEST_LOG"
}

@test "restore rejects non-numeric and snapshot 0 with exit 2" {
  for bad in abc "1;id" "-1" "" 0 "1 2"; do
    run "$BASS" snapshot restore "$bad"
    [ "$status" -eq 2 ]
  done
  run "$BASS" snapshot restore
  [ "$status" -eq 2 ]
  ! grep -q 'bass-root' "$BASS_TEST_LOG"
}

@test "restore calls bass-root snapshot-restore <id> and asks to reboot" {
  run "$BASS" snapshot restore 11
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root snapshot-restore 11"
  assert_called "snapper --ambit classic rollback 11"
  [[ "$output" == *"reboot"* ]]
  ! grep -qE '^(systemctl|reboot|shutdown)' "$BASS_TEST_LOG"
}

@test "restore reports failure when rollback fails" {
  export BASS_STUB_FIXTURES="$BASS_ROOT/fx"
  mkdir -p "$BASS_STUB_FIXTURES"
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/snapper" "$BASS_STUB_FIXTURES/"
  echo "1 *rollback*" >"$BASS_STUB_FIXTURES/snapper.rc"
  run "$BASS" snapshot restore 11
  [ "$status" -eq 1 ]
}

@test "bass-root snapshot-restore re-validates the id itself" {
  for bad in abc "1;id" "-1" "" 0 "1 2" 007; do
    run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" snapshot-restore "$bad"
    [ "$status" -eq 2 ]
  done
  ! grep -q rollback "$BASS_TEST_LOG"
}

@test "create calls bass-root snapshot-create with the description" {
  run "$BASS" snapshot create "before tweaking"
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root snapshot-create before tweaking"
  assert_called "snapper -c root create --description before tweaking"
}

@test "create without a description is a usage error" {
  run "$BASS" snapshot create
  [ "$status" -eq 2 ]
}

@test "bass-root snapshot-create rejects a missing or control-char description" {
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" snapshot-create
  [ "$status" -eq 2 ]
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" snapshot-create $'a\nb'
  [ "$status" -eq 2 ]
  ! grep -q 'create' "$BASS_TEST_LOG"
}

@test "snapshot with no or unknown action is a usage error" {
  run "$BASS" snapshot
  [ "$status" -eq 2 ]
  run "$BASS" snapshot frobnicate
  [ "$status" -eq 2 ]
}

@test "snapper config keeps 10" {
  grep -qx 'NUMBER_LIMIT="10"' "$SETTINGS/snapper/root"
  grep -qx 'NUMBER_LIMIT_IMPORTANT="10"' "$SETTINGS/snapper/root"
  grep -qx 'NUMBER_CLEANUP="yes"' "$SETTINGS/snapper/root"
  grep -qx 'TIMELINE_CREATE="no"' "$SETTINGS/snapper/root"
  grep -qx 'SUBVOLUME="/"' "$SETTINGS/snapper/root"
  grep -qx 'FSTYPE="btrfs"' "$SETTINGS/snapper/root"
}

@test "sign hook runs after limine-snapper-sync hook" {
  hook="$SETTINGS/pacman-hooks/zz-bass-sbctl-sign.hook"
  [ -f "$hook" ]
  # libalpm runs hooks in filename order. Upstream's hook uses a numeric
  # prefix (see the hook's comment); "zz-" sorts after every such name.
  [[ "$(printf '%s\n' 95-limine-snapper-sync.hook 99-limine-snapper-sync.hook zz-bass-sbctl-sign.hook | LC_ALL=C sort | tail -n1)" == zz-bass-sbctl-sign.hook ]]
  grep -qx 'Exec = /usr/bin/sbctl sign-all' "$hook"
  grep -qx 'When = PostTransaction' "$hook"
}

@test "every manifest source exists and every settings file is listed" {
  man="$SETTINGS/files.manifest"
  [ -f "$man" ]
  listed="$(awk '!/^#/ && NF' "$man" | while read -r src dst mode; do
    [ -n "$src" ] && [ -n "$dst" ] && [ -n "$mode" ] || { echo "bad line: $src $dst $mode" >&2; exit 1; }
    [[ "$dst" == /* ]] || { echo "dst not absolute: $dst" >&2; exit 1; }
    [[ "$mode" =~ ^[0-7]{3,4}$ ]] || { echo "bad mode: $mode" >&2; exit 1; }
    [ -f "$SETTINGS/$src" ] || { echo "missing source: $src" >&2; exit 1; }
    echo "$src"
  done | LC_ALL=C sort)"
  actual="$(cd "$SETTINGS" && find . -type f ! -name PKGBUILD ! -name files.manifest | sed 's|^\./||' | LC_ALL=C sort)"
  [ "$listed" = "$actual" ]
}

@test "manifest installs snapper config and sign hook at the right paths" {
  grep -qE '^snapper/root /etc/snapper/configs/root ' "$SETTINGS/files.manifest"
  grep -qE '^pacman-hooks/zz-bass-sbctl-sign.hook /usr/share/libalpm/hooks/zz-bass-sbctl-sign.hook ' "$SETTINGS/files.manifest"
}
