load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  PKG="$BASS_REPO_DIR/packages/aur/wallpaper-engine-kde-plugin-git/PKGBUILD"
  export HOME=/home/tester
  unset XDG_CONFIG_HOME XDG_DATA_HOME
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  RC="$BASS_ROOT/home/tester/.config/plasma-org.kde.plasma.desktop-appletsrc"
  mkdir -p "${RC%/*}" "$BASS_ROOT/usr/share/plasma/wallpapers/com.github.catsout.wallpaperEngineKde"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

appletsrc() {
  cat >"$RC" <<'RC'
[ActionPlugins][0]
RightButton;NoModifier=org.kde.contextmenu

[Containments][1]
activityId=abc
formfactor=0
lastScreen=0
location=0
plugin=org.kde.plasma.folder
wallpaperplugin=com.github.catsout.wallpaperEngineKde

[Containments][1][Wallpaper][com.github.catsout.wallpaperEngineKde][General]
WallpaperSource=/home/tester/.local/share/Steam/steamapps/workshop/content/431960/123

[Containments][2]
activityId=abc
lastScreen=1
plugin=org.kde.plasma.folder
wallpaperplugin=org.kde.image

[Containments][3]
plugin=org.kde.panel
wallpaperplugin=org.kde.image
RC
}

@test "the plugin mirror is pinned to a commit and installs the catsout plugin id" {
  grep -q '#commit=${_commit}' "$PKG"
  grep -qE '^_commit=[0-9a-f]{40}$' "$PKG"
  ! grep -q '^pkgver()' "$PKG" || false
  grep -q 'com.github.catsout.wallpaperEngineKde' "$PKG"
}

@test "pkgver ends in the short form of the pinned commit" {
  c="$(sed -n 's/^_commit=//p' "$PKG")"
  grep -qE "^pkgver=[0-9.]+\.r[0-9]+\.g${c:0:7}\$" "$PKG"
}

@test "INSTALL.md explains Video vs Scene wallpapers and replacing hand-built packages" {
  D="$BASS_REPO_DIR/docs/INSTALL.md"
  grep -q 'Type: Video' "$D"
  grep -qi 'Scene' "$D"
  grep -q 'bass-packages' "$D"
  grep -q 'sudo pacman -U' "$D"
  grep -q 'joycond' "$D"
}

@test "reset switches only plugin desktops to the image wallpaper and restarts Plasma" {
  appletsrc
  cp "$RC" "$BASS_ROOT/before"
  run "$BASS" wallpaper reset
  [ "$status" -eq 0 ]
  ! grep -qx 'wallpaperplugin=com.github.catsout.wallpaperEngineKde' "$RC" || false
  # exactly one line differs
  [ "$(diff "$BASS_ROOT/before" "$RC" | grep -c '^>')" -eq 1 ]
  diff "$BASS_ROOT/before" "$RC" | grep -qx '> wallpaperplugin=org.kde.image'
  # the plugin's own settings are kept
  grep -q 'WallpaperSource=' "$RC"
  assert_called "systemctl --user stop plasma-plasmashell.service"
  assert_called "systemctl --user start plasma-plasmashell.service"
  # stop happens before start
  grep 'plasma-plasmashell' "$BASS_TEST_LOG" | head -1 | grep -q stop
}

@test "reset with no plugin desktop changes nothing and restarts nothing" {
  appletsrc
  sed -i 's/=com.github.catsout.wallpaperEngineKde$/=org.kde.image/' "$RC"
  cp "$RC" "$BASS_ROOT/before"
  run "$BASS" wallpaper reset
  [ "$status" -eq 0 ]
  cmp "$BASS_ROOT/before" "$RC"
  ! grep -q systemctl "$BASS_TEST_LOG" || false
  rm -f "$RC"
  run "$BASS" wallpaper reset
  [ "$status" -eq 0 ]
}

@test "reset works while plasmashell is down (stop fails)" {
  appletsrc
  echo "5 --user stop*" >"$FX/systemctl.rc"
  run "$BASS" wallpaper reset
  [ "$status" -eq 0 ]
  ! grep -qx 'wallpaperplugin=com.github.catsout.wallpaperEngineKde' "$RC"
}

@test "setup points every desktop at the Workshop library and pauses in games and Boost" {
  mkdir -p "$BASS_ROOT/home/tester/.local/share/Steam/steamapps"
  mkdir -p "$BASS_ROOT/mnt/games/SteamLibrary/steamapps/workshop/content/431960"
  printf '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"/home/tester/.local/share/Steam"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"/mnt/games/SteamLibrary"\n\t}\n}\n' \
    >"$BASS_ROOT/home/tester/.local/share/Steam/steamapps/libraryfolders.vdf"
  run "$BASS" wallpaper setup
  [ "$status" -eq 0 ]
  grep -q 'qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript desktops().forEach' "$BASS_TEST_LOG"
  grep -q 'writeConfig("SteamLibraryPath", "/mnt/games/SteamLibrary")' "$BASS_TEST_LOG"
  grep -q 'writeConfig("PauseMode", 5)' "$BASS_TEST_LOG"
  grep -q 'writeConfig("PauseOnGamemode", true)' "$BASS_TEST_LOG"
  grep -q '"Wallpaper", "com.github.catsout.wallpaperEngineKde", "General"' "$BASS_TEST_LOG"
}

@test "setup falls back to the main Steam folder; no Steam exits 3; desktop down exits 3" {
  run "$BASS" wallpaper setup
  [ "$status" -eq 3 ]
  mkdir -p "$BASS_ROOT/home/tester/.local/share/Steam/steamapps"
  run "$BASS" wallpaper setup
  [ "$status" -eq 0 ]
  grep -q 'writeConfig("SteamLibraryPath", "/home/tester/.local/share/Steam")' "$BASS_TEST_LOG"
  echo "1 *" >"$FX/qdbus6.rc"
  run "$BASS" wallpaper setup
  [ "$status" -eq 3 ]
}

@test "status reports plugin and use" {
  appletsrc
  run "$BASS" wallpaper status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.plugin == true and .in_use == true'
}

@test "wallpaper.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/wallpaper.sh"
}
