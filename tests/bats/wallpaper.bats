load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  PKG="$BASS_REPO_DIR/packages/aur/wallpaper-engine-kde-plugin-captsilver/PKGBUILD"
  OLD=com.github.catsout.wallpaperEngineKde
  NEW=com.github.captsilver.wallpaperEngineKde
  export HOME=/home/tester
  unset XDG_CONFIG_HOME XDG_DATA_HOME
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  RC="$BASS_ROOT/home/tester/.config/plasma-org.kde.plasma.desktop-appletsrc"
  mkdir -p "${RC%/*}" "$BASS_ROOT/usr/share/plasma/wallpapers/$NEW"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

# appletsrc [id]: desktop 1 uses the plugin id (default: the new CaptSilver id)
appletsrc() {
  sed "s/@ID@/${1:-$NEW}/g" >"$RC" <<'RC'
[ActionPlugins][0]
RightButton;NoModifier=org.kde.contextmenu

[Containments][1]
activityId=abc
formfactor=0
lastScreen=0
location=0
plugin=org.kde.plasma.folder
wallpaperplugin=@ID@

[Containments][1][Wallpaper][@ID@][General]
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

@test "the CaptSilver plugin is pinned to a commit and installs the captsilver plugin id" {
  grep -q 'github.com/CaptSilver/wallpaper-engine-kde-plugin.git#commit=${_commit}' "$PKG"
  grep -qE '^_commit=[0-9a-f]{40}$' "$PKG"
  ! grep -q '^pkgver()' "$PKG" || false
  grep -q "$NEW" "$PKG"
  grep -q 'git submodule update --init --force --recursive' "$PKG"
  grep -qx 'pkgname=wallpaper-engine-kde-plugin-captsilver' "$PKG"
  grep -qx "license=('GPL-2.0-only')" "$PKG"
  # builds with clang like upstream; CI's portable flags come from makepkg.conf
  grep -q "'clang'" "$PKG"
  # upstream's scoped -Werror (clang only) is switched off: a newer compiler
  # warning must not fail the build
  grep -q 'WekWerrorScoped.cmake' "$PKG"
  ! grep -q 'native' "$PKG" || false
}

@test "the old RainyPixel package is gone and pacman swaps it for the new one" {
  [ ! -e "$BASS_REPO_DIR/packages/aur/wallpaper-engine-kde-plugin-git" ]
  grep -qx "replaces=('wallpaper-engine-kde-plugin-git')" "$PKG"
  grep -q "^conflicts=(.*'wallpaper-engine-kde-plugin-git'" "$PKG"
  grep -q "^provides=('wallpaper-engine-kde-plugin')" "$PKG"
}

@test "pkgver is the upstream tag plus commits and the short form of the pinned commit" {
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
  ! grep -qx "wallpaperplugin=$NEW" "$RC" || false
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
  sed -i "s/=$NEW\$/=org.kde.image/" "$RC"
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
  ! grep -qx "wallpaperplugin=$NEW" "$RC"
}

@test "setup points every desktop at the Workshop library and pauses in fullscreen games" {
  mkdir -p "$BASS_ROOT/home/tester/.local/share/Steam/steamapps"
  mkdir -p "$BASS_ROOT/mnt/games/SteamLibrary/steamapps/workshop/content/431960"
  printf '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"/home/tester/.local/share/Steam"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"/mnt/games/SteamLibrary"\n\t}\n}\n' \
    >"$BASS_ROOT/home/tester/.local/share/Steam/steamapps/libraryfolders.vdf"
  run "$BASS" wallpaper setup
  [ "$status" -eq 0 ]
  grep -q 'qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript desktops().forEach' "$BASS_TEST_LOG"
  grep -q 'writeConfig("SteamLibraryPath", "/mnt/games/SteamLibrary")' "$BASS_TEST_LOG"
  grep -q 'writeConfig("PauseMode", 5)' "$BASS_TEST_LOG"
  # the CaptSilver plugin has no GameMode pause key
  ! grep -q 'PauseOnGamemode' "$BASS_TEST_LOG" || false
  grep -q "\"Wallpaper\", \"$NEW\", \"General\"" "$BASS_TEST_LOG"
  ! grep -q "$OLD" "$BASS_TEST_LOG" || false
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

# ---- 1.4: one-time move from the RainyPixel (catsout id) plugin -------------

# old_appletsrc: a 1.3 desktop on the old plugin: settings the new plugin knows,
# two it does not (PauseOnGamemode, SpanScreens), and VideoBackend=0
# (QtMultimedia, no longer installed); a second monitor whose old settings
# stay behind after `bass wallpaper reset`; a panel.
old_appletsrc() {
  cat >"$RC" <<RC
[ActionPlugins][0]
RightButton;NoModifier=org.kde.contextmenu

[Containments][1]
activityId=abc
formfactor=0
lastScreen=0
location=0
plugin=org.kde.plasma.folder
wallpaperplugin=$OLD

[Containments][1][Wallpaper][$OLD][General]
CustomConf={"123":{"schemecolor":"0.1 0.2 0.3"}}
PauseMode=5
PauseOnGamemode=true
SpanScreens=false
SteamLibraryPath[\$e]=\$HOME/.local/share/Steam
VideoBackend=0
Volume=40
WallpaperSource[\$e]=\$HOME/.local/share/Steam/steamapps/workshop/content/431960/123/scene.pkg
WallpaperWorkShopId=123

[Containments][2]
activityId=abc
lastScreen=1
plugin=org.kde.plasma.folder
wallpaperplugin=org.kde.image

[Containments][2][Wallpaper][$OLD][General]
WallpaperSource=/mnt/games/SteamLibrary/steamapps/workshop/content/431960/456

[Containments][2][Wallpaper][org.kde.image][General]
Image=file:///usr/share/wallpapers/Bass

[Containments][3]
plugin=org.kde.panel
wallpaperplugin=org.kde.image
RC
}

# group <name>: the lines of one [group] of $RC (without the header)
group() {
  awk -v g="$1" '/^\[/{on=($0==g); next} on && NF' "$RC"
}

@test "migrate moves desktops on the old plugin id to the new one and keeps their settings" {
  old_appletsrc
  cp "$RC" "$BASS_ROOT/before"
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  ! grep -qx "wallpaperplugin=$OLD" "$RC" || false
  [ "$(group '[Containments][1]' | grep '^wallpaperplugin=')" = "wallpaperplugin=$NEW" ]
  # the keys the new plugin has carry over; the rest are left to its defaults
  [ "$(group "[Containments][1][Wallpaper][$NEW][General]")" = "$(printf '%s\n' \
    'CustomConf={"123":{"schemecolor":"0.1 0.2 0.3"}}' PauseMode=5 \
    'SteamLibraryPath[$e]=$HOME/.local/share/Steam' Volume=40 \
    'WallpaperSource[$e]=$HOME/.local/share/Steam/steamapps/workshop/content/431960/123/scene.pkg' \
    WallpaperWorkShopId=123)" ]
  # KConfig Path entries keep their [$e] flag and the unexpanded $HOME
  grep -qxF 'WallpaperSource[$e]=$HOME/.local/share/Steam/steamapps/workshop/content/431960/123/scene.pkg' "$RC"
  # the second monitor (image wallpaper now) keeps its Wallpaper Engine pick for later
  [ "$(group "[Containments][2][Wallpaper][$NEW][General]")" = \
    "WallpaperSource=/mnt/games/SteamLibrary/steamapps/workshop/content/431960/456" ]
  [ "$(group '[Containments][2]' | grep '^wallpaperplugin=')" = wallpaperplugin=org.kde.image ]
  # nothing else changed: drop the new groups and the one rewritten line, and
  # the file is the old one
  awk -v n="$NEW" '/^\[/{skip=index($0,"[Wallpaper][" n "]")>0} !skip' "$RC" |
    sed "s/^wallpaperplugin=$NEW\$/wallpaperplugin=$OLD/" | cat -s >"$BASS_ROOT/after"
  cat -s "$BASS_ROOT/before" | diff - "$BASS_ROOT/after"
  [ "$(stat -c %a "$RC")" = "$(stat -c %a "$BASS_ROOT/before")" ]
}

@test "migrate twice changes nothing the second time" {
  old_appletsrc
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  cp "$RC" "$BASS_ROOT/once"
  ino="$(stat -c %i "$RC")"
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  cmp "$BASS_ROOT/once" "$RC"
  [ "$(stat -c %i "$RC")" = "$ino" ]
  # without the marker the rewrite itself is a no-op on a moved file
  rm "$BASS_ROOT/home/tester/.local/state/bass/wallpaper-captsilver-migrated"
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  cmp "$BASS_ROOT/once" "$RC"
  [ "$(stat -c %i "$RC")" = "$ino" ]
}

@test "migrate and reset edit the target of a symlinked appletsrc and keep the link" {
  old_appletsrc
  mkdir -p "$BASS_ROOT/dotfiles"
  mv "$RC" "$BASS_ROOT/dotfiles/appletsrc"
  ln -s "$BASS_ROOT/dotfiles/appletsrc" "$RC"
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  [ -L "$RC" ]
  grep -qx "wallpaperplugin=$NEW" "$BASS_ROOT/dotfiles/appletsrc"
  run "$BASS" wallpaper reset
  [ "$status" -eq 0 ]
  [ -L "$RC" ]
  ! grep -q '^wallpaperplugin=com.github' "$BASS_ROOT/dotfiles/appletsrc" || false
}

@test "migrate leaves a file without the old id untouched, and no file is fine" {
  appletsrc
  cp "$RC" "$BASS_ROOT/before"
  ino="$(stat -c %i "$RC")"
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  cmp "$BASS_ROOT/before" "$RC"
  [ "$(stat -c %i "$RC")" = "$ino" ]
  rm -f "$RC"
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  [ ! -e "$RC" ]
}

@test "migrate keeps settings already written for the new plugin" {
  old_appletsrc
  # bass wallpaper setup ran on 1.4 before the desktop restarted
  printf '\n[Containments][1][Wallpaper][%s][General]\nPauseMode=2\nSteamLibraryPath=/home/tester/.local/share/Steam\n' "$NEW" >>"$RC"
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  g="$(group "[Containments][1][Wallpaper][$NEW][General]")"
  grep -qx 'PauseMode=2' <<<"$g"
  grep -qx 'SteamLibraryPath=/home/tester/.local/share/Steam' <<<"$g"
  grep -qx 'WallpaperWorkShopId=123' <<<"$g"
  [ "$(grep -c '^PauseMode=' <<<"$g")" -eq 1 ]
  [ "$(grep -c "^\[Containments\]\[1\]\[Wallpaper\]\[$NEW\]\[General\]\$" "$RC")" -eq 1 ]
}

@test "migrate runs once: a setting the owner later sets back to default is not copied again" {
  old_appletsrc
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  [ -e "$BASS_ROOT/home/tester/.local/state/bass/wallpaper-captsilver-migrated" ]
  # KConfig drops a key that is set back to the plugin default
  sed -i '/^PauseMode=5$/d' "$RC"
  cp "$RC" "$BASS_ROOT/before"
  run "$BASS" wallpaper migrate
  [ "$status" -eq 0 ]
  cmp "$BASS_ROOT/before" "$RC"
}

@test "migrate does nothing while the desktop is running" {
  old_appletsrc
  cp "$RC" "$BASS_ROOT/before"
  echo plasmashell >"$FX/pgrep.running"
  run "$BASS" wallpaper migrate
  [ "$status" -eq 3 ]
  cmp "$BASS_ROOT/before" "$RC"
  [ ! -e "$BASS_ROOT/home/tester/.local/state/bass/wallpaper-captsilver-migrated" ]
}

@test "a failed migrate leaves the file untouched and no temp file behind" {
  old_appletsrc
  cp "$RC" "$BASS_ROOT/before"
  mkdir "$BASS_ROOT/failbin"
  printf '#!/bin/sh\nexit 1\n' >"$BASS_ROOT/failbin/mv"
  chmod +x "$BASS_ROOT/failbin/mv"
  PATH="$BASS_ROOT/failbin:$PATH" run "$BASS" wallpaper migrate
  [ "$status" -eq 1 ]
  [[ "$output" == *"left as it was"* ]]
  [ ! -e "$BASS_ROOT/home/tester/.local/state/bass/wallpaper-captsilver-migrated" ]
  cmp "$BASS_ROOT/before" "$RC"
  [ "$(find "${RC%/*}" -name 'plasma-org.kde.plasma.desktop-appletsrc.*' | wc -l)" -eq 0 ]
}

@test "reset on a desktop still on the old id moves it, then switches to the image wallpaper" {
  old_appletsrc
  run "$BASS" wallpaper reset
  [ "$status" -eq 0 ]
  ! grep -q "^wallpaperplugin=com.github" "$RC" || false
  grep -qx 'WallpaperWorkShopId=123' <<<"$(group "[Containments][1][Wallpaper][$NEW][General]")"
  grep 'plasma-plasmashell' "$BASS_TEST_LOG" | head -1 | grep -q stop
}

@test "status counts a desktop still on the old id as in use" {
  old_appletsrc
  run "$BASS" wallpaper status --json
  echo "$output" | jq -e '.in_use == true'
}

@test "the move runs at login before plasmashell starts, never blocks it, and adds no unit" {
  D="$BASS_REPO_DIR/packages/bass-cli/systemd/plasma-plasmashell.service.d/bass-wallpaper-migrate.conf"
  [ -f "$D" ]
  grep -qx '\[Service\]' "$D"
  grep -qE '^ExecStartPre=-/usr/bin/timeout (-k [0-9]+ )?[0-9]+ /usr/bin/bass wallpaper migrate$' "$D"
  ! grep -q 'WantedBy\|\[Install\]' "$D" || false
  grep -q 'systemd/plasma-plasmashell.service.d/bass-wallpaper-migrate.conf' "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  grep -q 'usr/lib/systemd/user/plasma-plasmashell.service.d/bass-wallpaper-migrate.conf' "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  grep -q 'wallpaper "setup reset status migrate"' "$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
}

@test "INSTALL and RELEASE-CHECKS cover the 1.4 plugin switch" {
  D="$BASS_REPO_DIR/docs/INSTALL.md"
  sed -n '/^## 11\. New in Bass 1\.4/,/^## 12/p' "$D" | grep -q 'Scene wallpapers'
  sed -n '/^## 11\. New in Bass 1\.4/,/^## 12/p' "$D" | grep -q 'pick your wallpaper again'
  grep -q 'pkgs/wallpaper-engine-kde-plugin-captsilver-\*.pkg.tar.zst' "$D"
  ! grep -q 'wallpaper-engine-kde-plugin-git-\*' "$D" || false
  ! grep -q 'while Bass Boost is on' "$D" || false
  R="$BASS_REPO_DIR/docs/RELEASE-CHECKS.md"
  grep -q 'D14s\. Wallpaper Engine' "$R"
  sed -n '/D14s\./,/^- \[ \] \*\*D14t\|^## /p' "$R" | grep -q 'coredumpctl list --since today'
}

@test "wallpaper.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/wallpaper.sh"
}
