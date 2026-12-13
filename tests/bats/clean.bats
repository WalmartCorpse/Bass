load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export HOME=/home/tester
  unset XDG_DATA_HOME
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  STEAM="$BASS_ROOT/home/tester/.local/share/Steam/steamapps"
  # pacman: -Qdtq lists two orphans, -Qi gives their sizes, the rest logs only
  mkdir -p "$BASS_ROOT/bin"
  cat >"$BASS_ROOT/bin/pacman" <<SH
#!/usr/bin/env bash
printf 'pacman %s\n' "\$*" >>"$BASS_TEST_LOG"
case "\$1" in
  -Qdtq) [ -e "$BASS_ROOT/no-orphans" ] || printf 'libfoo\nlibbar\n' ;;
  -Qi) printf 'Name            : libfoo\nInstalled Size  : 2.00 MiB\n\nName            : libbar\nInstalled Size  : 1.00 MiB\n' ;;
esac
exit 0
SH
  chmod +x "$BASS_ROOT/bin/pacman"
  # paccache: old versions found by -dk2; uninstalled-package run (-duk0) finds none
  cat >"$BASS_ROOT/bin/paccache" <<SH
#!/usr/bin/env bash
printf 'paccache %s\n' "\$*" >>"$BASS_TEST_LOG"
case "\$*" in
  -dk2) cat "$FX/paccache" ;;
  -duk0) echo '==> no candidate packages found for pruning' ;;
esac
exit 0
SH
  chmod +x "$BASS_ROOT/bin/paccache"
  export PATH="$BASS_ROOT/bin:$PATH"
  printf '==> finished dry run: 12 candidates (disk space saved: 1.50 GiB)\n' >"$FX/paccache"
  printf 'Archived and active journals take up 1.5G in the file system.\n' >"$FX/journalctl"
  # Steam: game 100 installed, game 200 uninstalled (stale cache)
  mkdir -p "$STEAM/shadercache/100" "$STEAM/shadercache/200"
  head -c 4096 /dev/zero >"$STEAM/shadercache/200/cache.bin"
  : >"$STEAM/appmanifest_100.acf"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

@test "check reports every item with sizes and deletes nothing" {
  run "$BASS" clean check --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '[.items[].id] == ["pkgcache","orphans","journal","shadercache"]'
  echo "$output" | jq -e '.items[0].bytes == 1610612736'
  echo "$output" | jq -e '.items[1].bytes == 3145728 and (.items[1].detail | test("libfoo"))'
  echo "$output" | jq -e '.items[2].bytes == (1610612736 - 524288000)'
  echo "$output" | jq -e '.items[3].bytes > 0 and (.items[3].detail | test("1 uninstalled"))'
  ! grep -q 'pkexec-direct' "$BASS_TEST_LOG"
  ! grep -qE 'paccache -r|pacman -R|vacuum' "$BASS_TEST_LOG"
  [ -d "$STEAM/shadercache/200" ] && [ -d "$STEAM/shadercache/100" ]
}

@test "check --notify sends one notification when something can be freed" {
  run "$BASS" clean check --notify
  [ "$status" -eq 0 ]
  [ "$(grep -c '^notify-send' "$BASS_TEST_LOG")" -eq 1 ]
  grep -q 'Nothing is deleted without your OK' "$BASS_TEST_LOG"
}

@test "check --notify stays quiet when there is nothing to clean" {
  printf '==> no candidate packages found for pruning\n' >"$FX/paccache"
  printf 'Archived and active journals take up 100.0M in the file system.\n' >"$FX/journalctl"
  touch "$BASS_ROOT/no-orphans"
  rm -rf "$STEAM/shadercache/200"
  run "$BASS" clean check --notify
  [ "$status" -eq 0 ]
  ! grep -q '^notify-send' "$BASS_TEST_LOG"
}

@test "run asks per item and anything but yes deletes nothing" {
  run "$BASS" clean run <<<$'n\n\nmaybe\nN\n'
  [ "$status" -eq 0 ]
  [ "$(grep -c 'skipped' <<<"$output")" -eq 4 ]
  ! grep -q 'pkexec-direct' "$BASS_TEST_LOG"
  [ -d "$STEAM/shadercache/200" ]
}

@test "run with no answer at all (no terminal) deletes nothing" {
  run "$BASS" clean run </dev/null
  [ "$status" -eq 0 ]
  ! grep -q 'pkexec-direct' "$BASS_TEST_LOG"
  [ -d "$STEAM/shadercache/200" ]
}

@test "run cleans exactly the items answered yes" {
  run "$BASS" clean run <<<$'y\nn\nn\nyes\n'
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root clean-pkgcache"
  assert_called "paccache -rk2"
  ! grep -q 'clean-orphans\|clean-journal' "$BASS_TEST_LOG"
  [ ! -e "$STEAM/shadercache/200" ]
  [ -d "$STEAM/shadercache/100" ]
}

@test "run --yes cleans only the named items" {
  run "$BASS" clean run --yes orphans journal
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root clean-orphans"
  assert_called "pacman -Rns --noconfirm libfoo libbar"
  assert_called "journalctl --vacuum-size=500M"
  ! grep -q 'clean-pkgcache' "$BASS_TEST_LOG"
  [ -d "$STEAM/shadercache/200" ]
}

@test "run --yes without items, or an unknown item, is a usage error" {
  run "$BASS" clean run --yes
  [ "$status" -eq 2 ]
  run "$BASS" clean run --yes snapshots
  [ "$status" -eq 2 ]
  ! grep -q 'pkexec-direct' "$BASS_TEST_LOG"
}

@test "shader caches in a second Steam library count as installed" {
  mkdir -p "$BASS_ROOT/mnt/lib2/steamapps"
  : >"$BASS_ROOT/mnt/lib2/steamapps/appmanifest_200.acf"
  printf '"libraryfolders"\n{\n\t"1"\n\t{\n\t\t"path"\t\t"/mnt/lib2"\n\t}\n}\n' >"$STEAM/libraryfolders.vdf"
  run "$BASS" clean check --json
  echo "$output" | jq -e '.items[3].bytes == 0'
}

@test "the monthly reminder timer only checks and is enabled for users" {
  grep -qx 'OnCalendar=monthly' "$SETTINGS/systemd-user/bass-clean-reminder.timer"
  grep -qx 'Persistent=true' "$SETTINGS/systemd-user/bass-clean-reminder.timer"
  grep -qx 'ExecStart=/usr/bin/bass clean check --notify' "$SETTINGS/systemd-user/bass-clean-reminder.service"
  grep -qx 'enable bass-clean-reminder.timer' "$SETTINGS/systemd/81-bass-settings-user.preset"
  grep -q 'bass-clean-reminder.timer' "$SETTINGS/bass-settings.install"
}

@test "clean.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/clean.sh"
}
