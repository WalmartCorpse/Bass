load helpers
bats_require_minimum_version 1.5.0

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
  -Rnsp) printf 'libfoo\nlibbar\nlibdep\n' ;;
  -Qi) if [ -e "$BASS_ROOT/tiny" ]; then printf 'Installed Size  : 0.00 B\nInstalled Size  : 1536.00 B\nInstalled Size  : 0.00 B\n';
       else printf 'Name            : libfoo\nInstalled Size  : 2.00 MiB\n\nName            : libbar\nInstalled Size  : 1.00 MiB\n\nName            : libdep\nInstalled Size  : 1.00 MiB\n'; fi ;;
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
  echo "$output" | jq -e '[.items[].id] == ["pkgcache","orphans","journal","shadercache","shaderall"]'
  echo "$output" | jq -e '.items[0].bytes == 1610612736'
  echo "$output" | jq -e '.items[1].bytes == 4194304 and (.items[1].detail | test("3 unused packages: libfoo libbar libdep"))'
  echo "$output" | jq -e '.items[2].bytes == (1610612736 - 524288000)'
  echo "$output" | jq -e '.items[3].bytes > 0 and (.items[3].detail | test("1 uninstalled"))'
  ! grep -q 'pkexec-direct' "$BASS_TEST_LOG" || false
  ! grep -qE 'paccache -r|pacman -Rns? |--vacuum' "$BASS_TEST_LOG" || false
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
  ! grep -q 'pkexec-direct' "$BASS_TEST_LOG" || false
  [ -d "$STEAM/shadercache/200" ]
}

@test "run with no answer at all (no terminal) deletes nothing" {
  run "$BASS" clean run </dev/null
  [ "$status" -eq 0 ]
  ! grep -q 'pkexec-direct' "$BASS_TEST_LOG" || false
  [ -d "$STEAM/shadercache/200" ]
}

@test "run cleans exactly the items answered yes" {
  run "$BASS" clean run <<<$'y\nn\nn\nyes\n'
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root clean-pkgcache"
  assert_called "paccache -rk2"
  ! grep -q 'clean-orphans\|clean-journal' "$BASS_TEST_LOG" || false
  [ ! -e "$STEAM/shadercache/200" ]
  [ -d "$STEAM/shadercache/100" ]
}

@test "run --yes cleans only the named items" {
  run "$BASS" clean run --yes orphans journal
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root clean-orphans"
  assert_called "pacman -Rns --noconfirm libfoo libbar"
  assert_called "journalctl --vacuum-size=500M"
  ! grep -q 'clean-pkgcache' "$BASS_TEST_LOG" || false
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

@test "orphans the prompt lists include their own dependencies (what pacman -Rns removes)" {
  run "$BASS" clean check --json
  assert_called "pacman -Rnsp --print-format %n libfoo libbar"
  echo "$output" | jq -e '.items[1].detail | test("libdep")'
}

@test "tiny packages (sizes in bytes) still give valid JSON and a named prompt" {
  touch "$BASS_ROOT/tiny"
  run "$BASS" clean check --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.items[1].bytes == 1536 and (.items[1].detail | test("libfoo"))'
  run "$BASS" clean run <<<$'n\nn\nn\nn\n'
  [[ "$output" == *"Clean orphans (3 unused packages: libfoo libbar libdep"* ]]
}

@test "non-Steam shortcut shader caches are not called uninstalled games" {
  mkdir -p "$STEAM/shadercache/3000000000"
  head -c 4096 /dev/zero >"$STEAM/shadercache/3000000000/x"
  run "$BASS" clean check --json
  echo "$output" | jq -e '.items[3].detail | test("of 1 uninstalled")'
  run "$BASS" clean run --yes shadercache
  [ -d "$STEAM/shadercache/3000000000" ]
}

@test "upgrading from 1.0 turns on the monthly reminder once; later upgrades leave it alone" {
  vercmp() { python3 -c 'import sys; a,b=[tuple(map(int,x.split("-")[0].split("."))) for x in sys.argv[1:]]; print((a>b)-(a<b))' "$1" "$2"; }
  # shellcheck disable=SC1091
  . "$SETTINGS/bass-settings.install"
  post_upgrade 1.1-1 1.0-1
  assert_called "systemctl --global preset bass-clean-reminder.timer"
  : >"$BASS_TEST_LOG"
  post_upgrade 1.2-1 1.1-1
  ! grep -q 'bass-clean-reminder' "$BASS_TEST_LOG" || false
  : >"$BASS_TEST_LOG"
  post_upgrade 1.3-1 1.2-1
  # (1.4 adds its own once-only preset, bass-net-measure.timer: shape.bats)
  ! grep -q 'bass-clean-reminder\|nvidia' "$BASS_TEST_LOG" || false
}

# --- 1.4: shader cache size and cleanup ---

# fake_game_running: a live process with a game-run record (bass_game_running)
fake_game_running() {
  export XDG_RUNTIME_DIR=/run/user/1000
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-run"
  sleep 60 &
  GAMEPID=$!
  echo APPID=100 >"$BASS_ROOT/run/user/1000/bass/game-run/$GAMEPID"
}

big_caches() { # <gib nvidia> <gib vkd3d> <gib nvidiav1>
  local h="$BASS_ROOT/home/tester/.cache"
  mkdir -p "$h/nvidia/GLCache" "$h/bass/vkd3d/100" "$STEAM/shadercache/100/nvidiav1"
  truncate -s "$1G" "$h/nvidia/GLCache/c"
  truncate -s "$2G" "$h/bass/vkd3d/100/c"
  truncate -s "$3G" "$STEAM/shadercache/100/nvidiav1/c"
}

@test "stale vkd3d caches are offered with Steam's stale caches" {
  local vk="$BASS_ROOT/home/tester/.cache/bass/vkd3d"
  mkdir -p "$vk/100" "$vk/200" "$vk/3000000000" "$vk/notanid"
  head -c 8192 /dev/zero >"$vk/200/c"
  head -c 8192 /dev/zero >"$vk/100/c"
  run "$BASS" clean check --json
  echo "$output" | jq -e '.items[3].detail | test("of 2 uninstalled")'
  run "$BASS" clean run --yes shadercache
  [ "$status" -eq 0 ]
  [ ! -e "$vk/200" ] && [ ! -e "$STEAM/shadercache/200" ]
  [ -d "$vk/100" ] && [ -d "$vk/3000000000" ] && [ -d "$vk/notanid" ]
}

@test "shaderall is 0 bytes at 20 GiB or less" {
  big_caches 10 9 0
  run "$BASS" clean check --json
  echo "$output" | jq -e '.items[4].id == "shaderall" and .items[4].bytes == 0'
  run "$BASS" clean run --yes shaderall
  [ "$status" -eq 0 ]
  [ -d "$BASS_ROOT/home/tester/.cache/nvidia" ]
}

@test "shaderall above 20 GiB lists and removes nvidia, vkd3d and nvidiav1 dirs only" {
  big_caches 12 6 3
  mkdir -p "$BASS_ROOT/home/tester/.cache/mesa_shader_cache" "$STEAM/shadercache/100/other" "$STEAM/common/Game"
  : >"$STEAM/common/Game/data.pak"
  run "$BASS" clean check --json
  echo "$output" | jq -e '.items[4].bytes > 21474836480 and (.items[4].detail | test("stutter"))'
  # overlaps shadercache: not counted twice
  echo "$output" | jq -e '.items[4].in_total == false and .total_bytes == ([.items[0:4][].bytes] | add)'
  run "$BASS" clean run --yes shaderall
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/home/tester/.cache/nvidia" ]
  [ ! -e "$BASS_ROOT/home/tester/.cache/bass/vkd3d" ]
  [ ! -e "$STEAM/shadercache/100/nvidiav1" ]
  [ -d "$BASS_ROOT/home/tester/.cache/mesa_shader_cache" ]
  [ -d "$STEAM/shadercache/100/other" ]
  [ -f "$STEAM/common/Game/data.pak" ]
}

@test "shaderall alone does not trigger the monthly notification" {
  big_caches 25 0 0
  printf '==> no candidate packages found for pruning\n' >"$FX/paccache"
  printf 'Archived and active journals take up 100.0M in the file system.\n' >"$FX/journalctl"
  touch "$BASS_ROOT/no-orphans"
  rm -rf "$STEAM/shadercache/200"
  run "$BASS" clean check --notify
  ! grep -q '^notify-send' "$BASS_TEST_LOG"
}

@test "shaderall refuses while a game runs" {
  big_caches 25 0 0
  fake_game_running
  run "$BASS" clean run --yes shaderall
  kill "$GAMEPID"
  [ "$status" -eq 1 ]
  [[ "$output" == *"a game is running"* ]]
  [ -d "$BASS_ROOT/home/tester/.cache/nvidia" ]
}

@test "stale shader caches are not cleaned while a game runs either" {
  fake_game_running
  run "$BASS" clean run --yes shadercache
  kill "$GAMEPID"
  [ "$status" -eq 1 ]
  [ -d "$STEAM/shadercache/200" ]
}

@test "a record of a dead game does not block shaderall" {
  big_caches 25 0 0
  export XDG_RUNTIME_DIR=/run/user/1000
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-run"
  echo APPID=100 >"$BASS_ROOT/run/user/1000/bass/game-run/999999"
  run "$BASS" clean run --yes shaderall
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/home/tester/.cache/nvidia" ]
}

@test "shaderall at exactly 20 GiB is 0 bytes; one byte more offers it" {
  local f="$BASS_ROOT/home/tester/.cache/nvidia/GLCache/c" over
  mkdir -p "${f%/*}"
  : >"$f"
  # du -sb counts the directories too: fill the file up to exactly 20 GiB
  over="$(du -sb "$BASS_ROOT/home/tester/.cache/nvidia" | cut -f1)"
  truncate -s $((21474836480 - over)) "$f"
  run "$BASS" clean check --json
  echo "$output" | jq -e '.items[4].bytes == 0'
  truncate -s $((21474836480 - over + 1)) "$f"
  run "$BASS" clean check --json
  echo "$output" | jq -e '.items[4].bytes == 21474836481'
}

@test "run shaderall says when its size could not be read, exit 1" {
  big_caches 25 0 0
  # a du that cannot read anything
  printf '#!/bin/sh\nexit 1\n' >"$BASS_ROOT/bin/du"
  chmod +x "$BASS_ROOT/bin/du"
  run --separate-stderr "$BASS" clean run --yes shaderall
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"bass clean: could not read the size of shaderall; nothing cleaned"* ]]
  [ -d "$BASS_ROOT/home/tester/.cache/nvidia" ]
  # an item nobody asked for is only skipped
  run "$BASS" clean run --yes journal
  [ "$status" -eq 0 ]
  [[ "$output" == *"skipped shaderall (could not read its size)"* ]]
}

@test "a symlinked shadercache/<id> is never removed" {
  big_caches 25 0 0
  local other="$BASS_ROOT/mnt/other"
  mkdir -p "$other/nvidiav1"
  : >"$other/nvidiav1/keep"
  ln -s "$other" "$STEAM/shadercache/300"
  : >"$STEAM/appmanifest_300.acf"
  run "$BASS" clean run --yes shaderall
  [ "$status" -eq 0 ]
  [ -f "$other/nvidiav1/keep" ]
  [ -L "$STEAM/shadercache/300" ]
  [ ! -e "$STEAM/shadercache/100/nvidiav1" ]
}
