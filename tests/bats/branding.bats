load helpers

setup() {
  setup_bass_env
  BR="$BASS_REPO_DIR/packages/bass-branding"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  MAN="$BR/files.manifest"
  LAYOUT="$BR/look-and-feel/org.bass.desktop/contents/layouts/org.kde.plasma.desktop-layout.js"
  HARNESS="$BASS_REPO_DIR/tests/branding/layout-harness.js"
}
teardown() { teardown_bass_env; }

manifest_dest() { awk -v s="$1" '$1==s {print $2}' "$MAN"; }
manifest_src() { awk -v d="$1" '$2==d {print $1}' "$MAN"; }

# ---- manifest ----------------------------------------------------------------

@test "every manifest source exists and every branding file is listed" {
  [ -f "$MAN" ]
  listed="$(awk '!/^#/ && NF' "$MAN" | while read -r src dst mode; do
    [ -n "$src" ] && [ -n "$dst" ] && [ -n "$mode" ] || { echo "bad line: $src $dst $mode" >&2; exit 1; }
    [[ "$dst" == /* ]] || { echo "dst not absolute: $dst" >&2; exit 1; }
    [[ "$mode" =~ ^[0-7]{3,4}$ ]] || { echo "bad mode: $mode" >&2; exit 1; }
    [ -f "$BR/$src" ] || { echo "missing source: $src" >&2; exit 1; }
    echo "$src"
  done | LC_ALL=C sort)"
  actual="$(cd "$BR" && find . -type f ! -name PKGBUILD ! -name files.manifest ! -name bass-branding.install | sed 's|^\./||' | LC_ALL=C sort)"
  [ "$listed" = "$actual" ]
}

@test "manifest has no duplicate destinations" {
  dup="$(awk '!/^#/ && NF {print $2}' "$MAN" | sort | uniq -d)"
  [ -z "$dup" ]
}

@test "branding never ships files owned by Arch packages (os-release, useradd)" {
  ! awk '!/^#/ && NF {print $2}' "$MAN" | grep -qE '^(/etc/os-release|/usr/lib/os-release|/etc/default/useradd)$' || false
}

@test "PKGBUILD is arch=any, uses the manifest and depends on what the zshrc and hooks need" {
  grep -q "^arch=('any')" "$BR/PKGBUILD"
  grep -q 'files.manifest' "$BR/PKGBUILD"
  for d in zsh zsh-autosuggestions zsh-syntax-highlighting plymouth fastfetch; do
    grep -E "^depends=" "$BR/PKGBUILD" | grep -q "'$d'"
  done
}

# ---- os-release --------------------------------------------------------------

@test "os-release values match Global Constraints" {
  f="$BR/os-release"
  run bash -c 'set -a; . "$1"; echo "$NAME|$ID|$ID_LIKE|$PRETTY_NAME|$VERSION_ID|$HOME_URL|$LOGO"' _ "$f"
  [ "$status" -eq 0 ]
  [ "$output" = 'Bass|bass|cachyos arch|Bass 1.5|1.5|https://github.com/WalmartCorpse/bass|bass' ]
  grep -qx 'NAME="Bass"' "$f"
  grep -qx 'ID=bass' "$f"
  grep -qx 'ID_LIKE="cachyos arch"' "$f"
  grep -qx 'PRETTY_NAME="Bass 1.5"' "$f"
  grep -qx 'VERSION_ID=1.5' "$f"
}

@test "os-release installs to /usr/share/bass and the hook script is wired" {
  [ "$(manifest_dest os-release)" = /usr/share/bass/os-release ]
  [ "$(manifest_dest libalpm/scripts/bass-branding)" = /usr/share/libalpm/scripts/bass-branding ]
  [ "$(manifest_dest libalpm/hooks/zz-bass-os-release.hook)" = /usr/share/libalpm/hooks/zz-bass-os-release.hook ]
}

@test "pacman hook re-runs the script after filesystem installs and upgrades" {
  h="$BR/libalpm/hooks/zz-bass-os-release.hook"
  grep -qx '\[Trigger\]' "$h"
  grep -qx 'Operation = Install' "$h"
  grep -qx 'Operation = Upgrade' "$h"
  grep -qx 'Type = Package' "$h"
  grep -qx 'Target = filesystem' "$h"
  grep -qx 'When = PostTransaction' "$h"
  grep -qx 'Exec = /usr/share/libalpm/scripts/bass-branding os-release' "$h"
}

@test "os-release hook sorts after any plausible CachyOS hook, so Bass wins" {
  mine="$(basename "$(manifest_dest libalpm/hooks/zz-bass-os-release.hook)")"
  [ "$mine" = zz-bass-os-release.hook ]
  for other in cachyos-branding.hook cachyos-os-release.hook os-release.hook 99-cachyos.hook 90-os-release.hook z-other.hook; do
    [ "$(printf '%s\n%s\n' "$mine" "$other" | LC_ALL=C sort | tail -1)" = "$mine" ]
  done
}

make_arch_root() { # a fake root as Arch's filesystem package leaves it
  mkdir -p "$BASS_ROOT/usr/lib" "$BASS_ROOT/usr/share/bass" "$BASS_ROOT/etc"
  printf 'NAME="Arch Linux"\nID=arch\n' >"$BASS_ROOT/usr/lib/os-release"
  ln -s ../usr/lib/os-release "$BASS_ROOT/etc/os-release"
  cp "$BR/os-release" "$BASS_ROOT/usr/share/bass/os-release"
}

@test "branding script rewrites os-release after a filesystem upgrade" {
  make_arch_root
  run env BASS_BRANDING_ROOT="$BASS_ROOT" "$BR/libalpm/scripts/bass-branding" os-release
  [ "$status" -eq 0 ]
  cmp "$BR/os-release" "$BASS_ROOT/usr/lib/os-release"
  [ -L "$BASS_ROOT/etc/os-release" ]
  [ "$(readlink "$BASS_ROOT/etc/os-release")" = ../usr/lib/os-release ]
  grep -qx 'ID=bass' "$BASS_ROOT/etc/os-release"
  # filesystem upgrade puts Arch back; the hook fixes it again
  printf 'NAME="Arch Linux"\nID=arch\n' >"$BASS_ROOT/usr/lib/os-release"
  run env BASS_BRANDING_ROOT="$BASS_ROOT" "$BR/libalpm/scripts/bass-branding" os-release
  [ "$status" -eq 0 ]
  cmp "$BR/os-release" "$BASS_ROOT/usr/lib/os-release"
  # no temp files left behind
  [ "$(ls "$BASS_ROOT/usr/lib")" = os-release ]
}

@test "branding script replaces a regular /etc/os-release with the symlink" {
  make_arch_root
  rm "$BASS_ROOT/etc/os-release"
  printf 'ID=arch\n' >"$BASS_ROOT/etc/os-release"
  run env BASS_BRANDING_ROOT="$BASS_ROOT" "$BR/libalpm/scripts/bass-branding" os-release
  [ "$status" -eq 0 ]
  [ -L "$BASS_ROOT/etc/os-release" ]
  grep -qx 'ID=bass' "$BASS_ROOT/etc/os-release"
}

@test "branding script fails clearly on missing source and bad usage" {
  run env BASS_BRANDING_ROOT="$BASS_ROOT" "$BR/libalpm/scripts/bass-branding" os-release
  [ "$status" -eq 1 ]
  [[ "$output" == *"os-release"* ]]
  run env BASS_BRANDING_ROOT="$BASS_ROOT" "$BR/libalpm/scripts/bass-branding" nonsense
  [ "$status" -eq 2 ]
}

@test "install script applies os-release and the Plymouth theme on first install" {
  inst="$BR/bass-branding.install"
  grep -q 'bass-branding os-release' "$inst"
  run bash -c '
    . "$1"
    post_install
    post_upgrade
  ' _ "$inst"
  # post_install/post_upgrade must not blow up when tools are missing
  [ "$status" -eq 0 ]
}

@test "post_install sets the Plymouth theme, post_upgrade does not" {
  inst="$BR/bass-branding.install"
  mkdir -p "$BASS_ROOT/bin"
  cp "$BASS_REPO_DIR/tests/stubs/systemctl" "$BASS_ROOT/bin/plymouth-set-default-theme"
  run env PATH="$BASS_ROOT/bin:$PATH" bash -c '. "$1"; post_install' _ "$inst"
  [ "$status" -eq 0 ]
  assert_called "plymouth-set-default-theme bass"
  : >"$BASS_TEST_LOG"
  run env PATH="$BASS_ROOT/bin:$PATH" bash -c '. "$1"; post_upgrade' _ "$inst"
  [ "$status" -eq 0 ]
  ! grep -q plymouth-set-default-theme "$BASS_TEST_LOG" || false
}

# ---- wallpapers ----------------------------------------------------------------

@test "one wallpaper: a valid 2560x1080 PNG (Plasma scales it for other screens)" {
  [ "$(identify -format '%wx%h' "$BR/wallpapers/bass-2560x1080.png")" = 2560x1080 ]
  [ "$(identify -format '%m' "$BR/wallpapers/bass-2560x1080.png")" = PNG ]
  [ "$(ls "$BR"/wallpapers/bass-[0-9]*.png | wc -l)" -eq 1 ]
  [ ! -e "$BR/tools" ]
}

@test "wallpaper installs as a KDE wallpaper package with a single image" {
  [ "$(manifest_dest wallpapers/bass-2560x1080.png)" = /usr/share/wallpapers/Bass/contents/images/2560x1080.png ]
  [ "$(awk '$2 ~ /wallpapers\/Bass\/contents\/images\//' "$MAN" | wc -l)" -eq 1 ]
  [ "$(manifest_dest wallpapers/metadata.json)" = /usr/share/wallpapers/Bass/metadata.json ]
  [ "$(manifest_dest wallpapers/bass-preview.png)" = /usr/share/wallpapers/Bass/contents/screenshot.png ]
  run jq -e '.KPlugin.Id == "Bass" and .KPackageStructure == "Wallpaper/Images" and (.KPlugin.Name | length > 0)' "$BR/wallpapers/metadata.json"
  [ "$status" -eq 0 ]
}

# ---- panel layout ----------------------------------------------------------------

EXPECTED_PINS='applications:steam.desktop,applications:app.zen_browser.zen.desktop,applications:vesktop.desktop,applications:org.kde.dolphin.desktop,applications:org.bass.controlcenter.desktop,applications:org.bass.boost-toggle.desktop,applications:org.kde.konsole.desktop,applications:grimoire.desktop'

@test "panel layout pins the apps in order" {
  command -v node >/dev/null || skip "node not installed"
  run node "$HARNESS" "$LAYOUT" 2
  [ "$status" -eq 0 ]
  pins="$(jq -r '.panels[0].widgets[] | select(.plugin=="org.kde.plasma.icontasks") | .config["General/launchers"]' <<<"$output")"
  [ "$pins" = "$EXPECTED_PINS" ]
}

@test "primary panel: bottom, screen 0, launcher then tasks then tray then clock" {
  command -v node >/dev/null || skip "node not installed"
  run node "$HARNESS" "$LAYOUT" 2
  [ "$status" -eq 0 ]
  [ "$(jq -r '.panels[0].location' <<<"$output")" = bottom ]
  [ "$(jq -r '.panels[0].screen' <<<"$output")" = 0 ]
  [ "$(jq -r '[.panels[0].widgets[].plugin] | join(",")' <<<"$output")" = org.kde.plasma.kickoff,org.kde.plasma.icontasks,org.kde.plasma.systemtray,org.kde.plasma.digitalclock ]
  # the primary panel shows windows from every screen
  [ "$(jq -r '.panels[0].widgets[1].config["General/showOnlyCurrentScreen"]' <<<"$output")" != true ]
}

@test "secondary panel: slim, other screen, task manager with only its own windows" {
  command -v node >/dev/null || skip "node not installed"
  run node "$HARNESS" "$LAYOUT" 2
  [ "$status" -eq 0 ]
  [ "$(jq -r '.panels | length' <<<"$output")" = 2 ]
  [ "$(jq -r '.panels[1].location' <<<"$output")" = bottom ]
  [ "$(jq -r '.panels[1].screen' <<<"$output")" = 1 ]
  [ "$(jq -r '[.panels[1].widgets[].plugin] | join(",")' <<<"$output")" = org.kde.plasma.icontasks ]
  [ "$(jq -r '.panels[1].widgets[0].config["General/showOnlyCurrentScreen"]' <<<"$output")" = true ]
  # slimmer than the main panel
  jq -e '.panels[1].height < .panels[0].height' <<<"$output"
}

@test "panel layout has the Bass Boost button right after the Control Center" {
  command -v node >/dev/null || skip "node not installed"
  run node "$HARNESS" "$LAYOUT" 1
  [ "$status" -eq 0 ]
  pins="$(jq -r '.panels[0].widgets[] | select(.plugin=="org.kde.plasma.icontasks") | .config["General/launchers"]' <<<"$output")"
  [[ ",$pins," == *",applications:org.bass.controlcenter.desktop,applications:org.bass.boost-toggle.desktop,"* ]]
}

@test "single-monitor layout makes only the main panel" {
  command -v node >/dev/null || skip "node not installed"
  run node "$HARNESS" "$LAYOUT" 1
  [ "$status" -eq 0 ]
  [ "$(jq -r '.panels | length' <<<"$output")" = 1 ]
}

@test "layout sets the Bass wallpaper on every desktop" {
  command -v node >/dev/null || skip "node not installed"
  run node "$HARNESS" "$LAYOUT" 2
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.desktops[] | .config["Wallpaper/org.kde.image/General/Image"]] | unique | join(",")' <<<"$output")" = file:///usr/share/wallpapers/Bass ]
  [ "$(jq -r '[.desktops[].wallpaperPlugin] | unique | join(",")' <<<"$output")" = org.kde.image ]
}

@test "look-and-feel package is org.bass.desktop and is the default" {
  lf="$BR/look-and-feel/org.bass.desktop"
  run jq -e '.KPlugin.Id == "org.bass.desktop" and .KPackageStructure == "Plasma/LookAndFeel"' "$lf/metadata.json"
  [ "$status" -eq 0 ]
  [ "$(manifest_dest look-and-feel/org.bass.desktop/metadata.json)" = /usr/share/plasma/look-and-feel/org.bass.desktop/metadata.json ]
  [ "$(manifest_dest look-and-feel/org.bass.desktop/contents/layouts/org.kde.plasma.desktop-layout.js)" = /usr/share/plasma/look-and-feel/org.bass.desktop/contents/layouts/org.kde.plasma.desktop-layout.js ]
  [ "$(manifest_dest look-and-feel/org.bass.desktop/contents/defaults)" = /usr/share/plasma/look-and-feel/org.bass.desktop/contents/defaults ]
  kg="$(manifest_src /etc/xdg/kdeglobals)"
  [ -n "$kg" ]
  awk '/^\[KDE\]/{g=1;next} /^\[/{g=0} g && /^LookAndFeelPackage=org.bass.desktop$/{f=1} END{exit !f}' "$BR/$kg"
}

# ---- loading screens (1.3): lock screen, login, Plasma splash, boot ------------------------

LF="look-and-feel/org.bass.desktop/contents"
PLY_IMAGES="logo.png glow.png bar.png"

# value of key $3 in [group] $2 of KDE-style ini $1 (group written as in the file, e.g. [a][b])
ini_get() { awk -v g="$2" -v k="$3" '$0==g {f=1; next} /^\[/ {f=0} f && index($0, k"=")==1 {print substr($0, length(k)+2)}' "$1"; }

@test "login / lock picture: a wallpaper package with 2560x1080 and 1920x1080 images" {
  for size in 2560x1080 1920x1080; do
    f="$BR/login/bass-login-$size.png"
    [ "$(identify -format '%wx%h %m' "$f")" = "$size PNG" ]
    [ "$(manifest_dest "login/bass-login-$size.png")" = "/usr/share/wallpapers/BassLogin/contents/images/$size.png" ]
  done
  [ "$(manifest_dest login/metadata.json)" = /usr/share/wallpapers/BassLogin/metadata.json ]
  [ "$(manifest_dest login/bass-login-preview.png)" = /usr/share/wallpapers/BassLogin/contents/screenshot.png ]
  run jq -e '.KPlugin.Id == "BassLogin" and .KPackageStructure == "Wallpaper/Images" and (.KPlugin.Name | length > 0)' "$BR/login/metadata.json"
  [ "$status" -eq 0 ]
}

@test "lock screen uses the login picture: /etc/xdg/kscreenlockerrc and the look-and-feel defaults" {
  # kscreenlocker reads [Greeter][Wallpaper][<plugin>][General] of kscreenlockerrc; Plasma 6's
  # look-and-feel manager does not copy kscreenlockerrc from contents/defaults, so the
  # system-wide file is what makes it work (the defaults entry is kept for the KCM).
  x="$BR/$(manifest_src /etc/xdg/kscreenlockerrc)"
  [ -f "$x" ]
  [ "$(ini_get "$x" '[Greeter]' WallpaperPlugin)" = org.kde.image ]
  [ "$(ini_get "$x" '[Greeter][Wallpaper][org.kde.image][General]' Image)" = file:///usr/share/wallpapers/BassLogin ]
  d="$BR/$LF/defaults"
  [ "$(ini_get "$d" '[kscreenlockerrc][Greeter][Wallpaper][org.kde.image][General]' Image)" = file:///usr/share/wallpapers/BassLogin ]
  # the picture it names is shipped
  awk '!/^#/ && NF {print $2}' "$MAN" | grep -qx '/usr/share/wallpapers/BassLogin/contents/images/2560x1080.png'
}

@test "SDDM: Breeze with the Bass login picture and its dark colour (no third-party theme)" {
  [ "$(manifest_dest sddm/zz-bass.conf)" = /usr/lib/sddm/sddm.conf.d/zz-bass.conf ]
  [ "$(manifest_dest sddm/theme.conf.user)" = /usr/share/sddm/themes/breeze/theme.conf.user ]
  awk '/^\[Theme\]/{g=1;next} /^\[/{g=0} g && /^Current=breeze$/{f=1} END{exit !f}' "$BR/sddm/zz-bass.conf"
  conf="$BR/sddm/theme.conf.user"
  [ "$(ini_get "$conf" '[General]' type)" = image ]
  [ "$(ini_get "$conf" '[General]' color)" = '#0b0d14' ]
  bg="$(ini_get "$conf" '[General]' background)"
  [ "$bg" = /usr/share/wallpapers/BassLogin/contents/images/2560x1080.png ]
  # SDDM points at a file the package ships
  src="$(manifest_src "$bg")"
  [ -n "$src" ] && [ -f "$BR/$src" ]
  ! awk '!/^#/ && NF {print $2}' "$MAN" | grep -q 'sddm/themes/bass' || false
}

# What SDDM ends up with: it reads /usr/lib/sddm/sddm.conf.d/* in name order and the
# last value wins. Arch's sddm ships default.conf there (`sddm --example-config`),
# with every key written out, the [Theme] ones blank.
sddm_theme_value() { # <key>
  local d="$BASS_ROOT/sddm.conf.d" src
  mkdir -p "$d"
  printf '[Theme]\nCurrent=\nCursorSize=\nCursorTheme=\nFont=\n' >"$d/default.conf"
  src="$(awk '!/^#/ && $2 ~ "^/usr/lib/sddm/sddm.conf.d/" {print $1, $2}' "$MAN")"
  while read -r s dest; do cp "$BR/$s" "$d/${dest##*/}"; done <<<"$src"
  # shellcheck disable=SC2046
  awk -F= -v k="$1" '/^\[/{g=($0=="[Theme]")} g && $1==k {v=substr($0,length(k)+2)} END{print v}' \
    $(printf '%s\n' "$d"/* | LC_ALL=C sort)
}

@test "SDDM: the Bass settings are not blanked by the sddm package's default.conf" {
  [ "$(sddm_theme_value Current)" = breeze ]
}

@test "SDDM: the boot login screen has the lock screen's font and cursor" {
  # Bass sets no font or cursor of its own, so the desktop and lock screen have Plasma 6's
  ! grep -qE '^(font|cursorTheme|cursorSize)=' "$BR/xdg/kdeglobals" "$BR/look-and-feel/org.bass.desktop/contents/defaults" || false
  [ "$(sddm_theme_value Font)" = "Noto Sans,10" ]
  [ "$(sddm_theme_value CursorTheme)" = breeze_cursors ]
}

@test "SDDM: the boot login picture is the lock screen's picture" {
  lock="$(ini_get "$BR/$(manifest_src /etc/xdg/kscreenlockerrc)" '[Greeter][Wallpaper][org.kde.image][General]' Image)"
  bg="$(ini_get "$BR/$(manifest_src /usr/share/sddm/themes/breeze/theme.conf.user)" '[General]' background)"
  [ "$bg" = "${lock#file://}/contents/images/2560x1080.png" ]
  [ -n "$(manifest_src "$bg")" ]
}

@test "look-and-feel names its splash: Splash.qml, its images, ksplashrc defaults and /etc/xdg/ksplashrc" {
  [ "$(manifest_dest "$LF/splash/Splash.qml" | sed 's|.*/look-and-feel/||')" = org.bass.desktop/contents/splash/Splash.qml ]
  for img in $PLY_IMAGES; do
    [ "$(manifest_dest "$LF/splash/images/$img")" = "/usr/share/plasma/look-and-feel/org.bass.desktop/contents/splash/images/$img" ]
    grep -q "\"images/$img\"" "$BR/$LF/splash/Splash.qml"
  done
  [ "$(ini_get "$BR/$LF/defaults" '[ksplashrc][KSplash]' Theme)" = org.bass.desktop ]
  [ "$(ini_get "$BR/$LF/defaults" '[ksplashrc][KSplash]' Engine)" = KSplashQML ]
  # belt and braces: startplasma already writes Theme=org.bass.desktop to
  # ~/.config/kdedefaults/ksplashrc (in 1.2 too: the look-and-feel package falls back to
  # Breeze's Splash.qml, so it "has" a splash); the system-wide file is the default
  # under that, for a session where kdedefaults is missing
  x="$BR/$(manifest_src /etc/xdg/ksplashrc)"
  [ "$(ini_get "$x" '[KSplash]' Theme)" = org.bass.desktop ]
  [ "$(ini_get "$x" '[KSplash]' Engine)" = KSplashQML ]
  # ksplashqml contract: a root `stage` property; only QtQuick (loads without Plasma)
  grep -qE '^\s*property int stage' "$BR/$LF/splash/Splash.qml"
  [ "$(grep -E '^import ' "$BR/$LF/splash/Splash.qml")" = 'import QtQuick' ]
}

@test "Plymouth theme: script module named bass, images from make-splash.py, all installed" {
  p="$BR/plymouth/bass"
  grep -qx 'Name=Bass' "$p/bass.plymouth"
  grep -qx 'ModuleName=script' "$p/bass.plymouth"
  grep -qx 'ImageDir=/usr/share/plymouth/themes/bass' "$p/bass.plymouth"
  grep -qx 'ScriptFile=/usr/share/plymouth/themes/bass/bass.script' "$p/bass.plymouth"
  [ "$(manifest_dest plymouth/bass/bass.script)" = /usr/share/plymouth/themes/bass/bass.script ]
  [ "$(manifest_dest plymouth/bass/bass.plymouth)" = /usr/share/plymouth/themes/bass/bass.plymouth ]
  # the script loads exactly the generated images, and each one ships
  used="$(grep -o 'Image("[^"]*")' "$p/bass.script" | sed 's/Image("\(.*\)")/\1/' | sort -u | xargs)"
  [ "$used" = "$(tr ' ' '\n' <<<"$PLY_IMAGES" | sort | xargs)" ]
  for img in $PLY_IMAGES; do
    [ -f "$p/$img" ]
    [ "$(manifest_dest "plymouth/bass/$img")" = "/usr/share/plymouth/themes/bass/$img" ]
    grep -q "\"$img\"" "$BASS_REPO_DIR/scripts/make-splash.py"
  done
  [ "$(ls "$p" | sort | xargs)" = "$(printf '%s\n' bass.plymouth bass.script $PLY_IMAGES | sort | xargs)" ]
}

@test "Plymouth script parses (Plymouth 24 grammar) and runs on both screens, with prompts and a hotplug" {
  run python3 "$BASS_REPO_DIR/scripts/plymouth-preview.py" check "$BR/plymouth/bass" --displays 2560x1080,1920x1080 --frames 200
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
}

@test "Plymouth script keeps the password prompt and message handling" {
  s="$BR/plymouth/bass/bass.script"
  for f in SetRefreshFunction SetDisplayPasswordFunction SetDisplayNormalFunction \
           SetDisplayMessageFunction SetHideMessageFunction SetDisplayHotplugFunction; do
    grep -q "Plymouth\.$f(" "$s" || { echo "missing $f" >&2; false; }
  done
  # placed from the middle of the shared canvas, never from Window.GetX/GetY (which is
  # off centre when two screens of different widths are connected)
  ! grep -qE 'Window\.Get[XY]\(' "$s" || false
}

@test "Plymouth's own parser accepts bass.script (optional: PLYMOUTH_SRC=<plymouth source tree>)" {
  # Plymouth has no parse-only command, so this builds its parser from source when
  # PLYMOUTH_SRC names a source tree (e.g. plymouth-24.004.60 from the Arch or Ubuntu
  # source package) and gcc is there; plymouth-preview.py check runs either way.
  [ -n "${PLYMOUTH_SRC:-}" ] || skip "PLYMOUTH_SRC not set"
  command -v gcc >/dev/null || skip "gcc not installed"
  sp="$PLYMOUTH_SRC/src/plugins/splash/script" lp="$PLYMOUTH_SRC/src/libply"
  [ -f "$sp/script-parse.c" ] || skip "$PLYMOUTH_SRC is not a Plymouth source tree"
  b="$BASS_ROOT/build"
  mkdir -p "$b"
  : >"$b/config.h"
  gcc -DHAVE_CONFIG_H -D_GNU_SOURCE -I"$b" -I"$lp" -I"$sp" -I"$PLYMOUTH_SRC/src" -o "$b/plymouth-parse" \
    "$BASS_REPO_DIR/tests/branding/plymouth-parse.c" "$sp/script-parse.c" "$sp/script-scan.c" \
    "$sp/script-debug.c" "$sp/script.c" "$sp/script-object.c" \
    "$lp/ply-list.c" "$lp/ply-hashtable.c" "$lp/ply-bitarray.c" "$lp/ply-utils.c" "$lp/ply-logger.c" -lm
  run "$b/plymouth-parse" "$BR/plymouth/bass/bass.script"
  [ "$status" -eq 0 ]
  # and it rejects what plymouth-preview.py rejects
  printf 'fun f() { a = 1; };\n' >"$b/bad.script"
  run "$b/plymouth-parse" "$b/bad.script"
  [ "$status" -eq 1 ]
}

# ---- initramfs rebuild after an upgrade ------------------------------------------------------

@test "pacman hook rebuilds the initramfs when the boot splash or boot report changes" {
  h="$BR/libalpm/hooks/zz-bass-initramfs.hook"
  [ "$(manifest_dest libalpm/hooks/zz-bass-initramfs.hook)" = /usr/share/libalpm/hooks/zz-bass-initramfs.hook ]
  grep -qx '\[Trigger\]' "$h"
  grep -qx 'Operation = Install' "$h"
  grep -qx 'Operation = Upgrade' "$h"
  grep -qx 'Type = Path' "$h"
  # every file Plymouth's theme and the bass-report initramfs hook put in the initramfs
  for t in 'usr/share/plymouth/themes/bass/*' usr/lib/initcpio/install/bass-report \
           usr/share/bass/initcpio/bass-report.conf etc/mkinitcpio.conf.d/90-bass-report.conf \
           usr/bin/bass usr/lib/bass/common.sh usr/lib/bass/report.sh; do
    grep -qxF "Target = $t" "$h" || { echo "no target $t" >&2; false; }
  done
  # the targets are real: each is a file a Bass package installs (bass-cli installs
  # bin/bass and lib/*.sh from its PKGBUILD, the others through files.manifest)
  cli="$BASS_REPO_DIR/packages/bass-cli"
  for t in $(sed -n 's/^Target = //p' "$h"); do
    case "$t" in
      usr/bin/bass) [ -f "$cli/bin/bass" ] ;;
      usr/lib/bass/*.sh) [ -f "$cli/lib/${t##*/}" ] ;;
      *) awk '!/^#/ && NF {print $2}' "$BASS_REPO_DIR"/packages/*/files.manifest | sed 's|^/||' | grep -q "^${t//\*/.*}\$" ;;
    esac || { echo "target $t matches no Bass file" >&2; false; }
  done
  grep -qx 'When = PostTransaction' "$h"
  grep -qx 'Exec = /usr/share/libalpm/scripts/bass-branding initramfs' "$h"
  # once per transaction: no NeedsTargets (that would pass the paths; Exec still runs once)
  ! grep -q NeedsTargets "$h" || false
  # sorts after mkinitcpio's and Limine's own hooks
  for other in 90-mkinitcpio-install.hook 90-limine-mkinitcpio.hook 99-limine.hook; do
    [ "$(printf '%s\n%s\n' zz-bass-initramfs.hook "$other" | LC_ALL=C sort | tail -1)" = zz-bass-initramfs.hook ]
  done
}

initramfs_bin() { # initramfs_bin <name>...: stub commands in $BASS_ROOT/bin (the only PATH)
  mkdir -p "$BASS_ROOT/bin"
  local n; for n in "$@"; do  # builtins only: nothing else is on PATH
    printf '#!/bin/bash\nprintf "%%s\\n" "${0##*/}${*:+ $*}" >>"$BASS_TEST_LOG"\n' >"$BASS_ROOT/bin/$n"
    chmod +x "$BASS_ROOT/bin/$n"
  done
}
run_initramfs() { run env -i BASS_TEST_LOG="$BASS_TEST_LOG" PATH="$BASS_ROOT/bin" /bin/bash "$BR/libalpm/scripts/bass-branding" initramfs; }

@test "initramfs rebuild uses limine-mkinitcpio when installed (Limine's boot copies stay in step)" {
  initramfs_bin limine-mkinitcpio mkinitcpio
  run_initramfs
  [ "$status" -eq 0 ]
  assert_called limine-mkinitcpio
  ! grep -q '^mkinitcpio' "$BASS_TEST_LOG" || false
}

@test "initramfs rebuild falls back to mkinitcpio -P" {
  initramfs_bin mkinitcpio
  run_initramfs
  [ "$status" -eq 0 ]
  assert_called "mkinitcpio -P"
}

@test "initramfs rebuild never fails the transaction: a failed rebuild warns, no mkinitcpio is fine" {
  mkdir -p "$BASS_ROOT/bin"
  printf '#!/bin/bash\necho "==> ERROR: boom" >&2\nexit 1\n' >"$BASS_ROOT/bin/mkinitcpio"
  chmod +x "$BASS_ROOT/bin/mkinitcpio"
  run_initramfs
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARNING"*"mkinitcpio -P"* ]]
  rm "$BASS_ROOT/bin/mkinitcpio"
  run_initramfs
  [ "$status" -eq 0 ]
  [[ "$output" == *"not rebuilt"* ]]
}

@test "plymouth-preview catches broken scripts: missing ';', a stray '};', a missing image, an unknown call" {
  t="$BASS_ROOT/theme"
  mkdir -p "$t"
  printf '[Plymouth Theme]\nName=T\nModuleName=script\n[script]\nImageDir=/x\nScriptFile=/x/t.script\n' >"$t/t.plymouth"
  for bad in 'a = 1\nb = 2;\n' 'fun f() { a = 1; };\n' 'i = Image("nope.png");\n' 'Nothing.Here(1);\n' 'x = 1 +;\n'; do
    printf "$bad" >"$t/t.script"
    run python3 "$BASS_REPO_DIR/scripts/plymouth-preview.py" check "$t" --displays 640x480 --frames 3
    [ "$status" -eq 1 ] || { echo "accepted: $bad" >&2; false; }
  done
  printf 'fun f(a) { return a + 1; }\nx = f(1);\nif (x == 2) y = [1, 2]; else y = NULL;\n' >"$t/t.script"
  run python3 "$BASS_REPO_DIR/scripts/plymouth-preview.py" check "$t" --displays 640x480 --frames 3
  [ "$status" -eq 0 ]
}

@test "generated images have the sizes bass.script and Splash.qml expect" {
  s="$BR/plymouth/bass/bass.script"
  c() { sed -n "s/^$1 = \([0-9.]*\);.*/\1/p" "$s"; }
  [ "$(identify -format '%wx%h' "$BR/plymouth/bass/logo.png")" = "$(c LOGO)x$(c LOGO)" ]
  [ "$(identify -format '%wx%h' "$BR/plymouth/bass/glow.png")" = "$(c GLOW)x$(c GLOW)" ]
  [ "$(identify -format '%wx%h' "$BR/plymouth/bass/bar.png")" = "$(c BAR_W)x$(c BAR_H)" ]
  [ "$(c BAR_H)" -eq $(( $(c SEGS) * $(c SEG_PITCH) - ($(c SEG_PITCH) - $(c SEG_H)) )) ]
  # Splash.qml shows the same art: identical files
  for img in $PLY_IMAGES; do cmp "$BR/plymouth/bass/$img" "$BR/$LF/splash/images/$img"; done
  # and the same geometry in make-splash.py
  for k in LOGO GLOW BARS BAR_W BAR_PITCH SEGS SEG_H SEG_PITCH METER_GAP; do
    grep -qE "^$k = $(c "$k")\b" "$BASS_REPO_DIR/scripts/make-splash.py" || { echo "make-splash.py $k" >&2; false; }
  done
  q="$BR/$LF/splash/Splash.qml"
  grep -q "property int bars: $(c BARS)\$" "$q"
  grep -q "property int segs: $(c SEGS)\$" "$q"
  grep -q "px($(c BAR_W))" "$q"
  grep -q "px($(c BAR_H))" "$q"
  grep -q "px($(c LOGO))" "$q"
  grep -q "px($(c GLOW))" "$q"
}

@test "make-splash.py regenerates the same pixels" {
  out="$BASS_ROOT/art"
  run python3 "$BASS_REPO_DIR/scripts/make-splash.py" "$out"
  [ "$status" -eq 0 ]
  run python3 - "$BR" "$out" <<'PY'
import os, sys
import numpy as np
from PIL import Image
br, out = sys.argv[1:]
n = 0
for d, _, files in os.walk(out):
    for f in files:
        rel = os.path.relpath(os.path.join(d, f), out)
        a = np.asarray(Image.open(os.path.join(br, rel)), np.int16)
        b = np.asarray(Image.open(os.path.join(out, rel)), np.int16)
        assert a.shape == b.shape, rel
        assert np.abs(a - b).max() <= 1, rel
        n += 1
print(n)
PY
  [ "$status" -eq 0 ]
  [ "$output" -eq 9 ]
}

# ---- terminal ----------------------------------------------------------------------

@test "Konsole: Bass colorscheme and default profile" {
  [ "$(manifest_dest konsole/Bass.colorscheme)" = /usr/share/konsole/Bass.colorscheme ]
  [ "$(manifest_dest konsole/Bass.profile)" = /usr/share/konsole/Bass.profile ]
  grep -q '^\[Background\]' "$BR/konsole/Bass.colorscheme"
  grep -q '^\[Foreground\]' "$BR/konsole/Bass.colorscheme"
  grep -qx 'Description=Bass' "$BR/konsole/Bass.colorscheme"
  grep -qx 'ColorScheme=Bass' "$BR/konsole/Bass.profile"
  kr="$(manifest_src /etc/xdg/konsolerc)"
  [ -n "$kr" ]
  awk '/^\[Desktop Entry\]/{g=1;next} /^\[/{g=0} g && /^DefaultProfile=Bass.profile$/{f=1} END{exit !f}' "$BR/$kr"
}

@test "yakuake toggles on F12 and uses the Bass profile" {
  [ "$(manifest_dest yakuake/yakuakerc)" = /etc/xdg/yakuakerc ]
  # F12 is Yakuake's built-in default (stored in kglobalshortcutsrc); we must not bind anything else
  # no active (uncommented) key sets or rebinds a toggle shortcut
  ! grep -v '^[[:space:]]*#' "$BR/yakuake/yakuakerc" | grep -qiE 'toggle|F12|shortcut' || false
  # the only mention of F12 is the explanatory comment
  grep -q '^# F12 toggles Yakuake by default' "$BR/yakuake/yakuakerc"
  awk '/^\[Desktop Entry\]/{g=1;next} /^\[/{g=0} g && /^DefaultProfile=Bass.profile$/{f=1} END{exit !f}' "$BR/yakuake/yakuakerc"
}

@test "default shell is zsh for new users: skel zshrc, and no clash with shadow's useradd" {
  [ "$(manifest_dest zsh/zshrc)" = /etc/skel/.zshrc ]
  z="$BR/zsh/zshrc"
  grep -q 'compinit' "$z"
  grep -q 'vcs_info' "$z"
  grep -q "%~" "$z"
  grep -q 'zsh-autosuggestions.zsh' "$z"
  grep -q 'zsh-syntax-highlighting.zsh' "$z"
  # syntax highlighting must be sourced last, after autosuggestions
  a="$(grep -n 'source .*zsh-autosuggestions.zsh' "$z" | head -1 | cut -d: -f1)"
  h="$(grep -n 'source .*zsh-syntax-highlighting.zsh' "$z" | head -1 | cut -d: -f1)"
  [ -n "$a" ] && [ -n "$h" ] && [ "$h" -gt "$a" ]
  # shell is chosen by the installer (Calamares users module), documented in the install script notes
  grep -q 'userShell' "$BR/README.md" 2>/dev/null || grep -rq 'userShell' "$BR/bass-branding.install"
}

@test "fastfetch config is valid JSON with a Bass logo file" {
  [ "$(manifest_dest fastfetch/config.jsonc)" = /etc/xdg/fastfetch/config.jsonc ]
  [ "$(manifest_dest fastfetch/logo.txt)" = /usr/share/bass/fastfetch/logo.txt ]
  # strip // comment lines, then parse
  run bash -c 'grep -v "^[[:space:]]*//" "$1" | jq -e ".logo.source == \"/usr/share/bass/fastfetch/logo.txt\" and (.modules | length > 3)"' _ "$BR/fastfetch/config.jsonc"
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$BR/fastfetch/logo.txt")" -ge 8 ]
}

# ---- controllers + Bluetooth (presets live in bass-settings) ------------------------------

@test "bluetooth is enabled at boot, joycond is not; packages stay installed" {
  p="$SETTINGS/systemd/81-bass-settings.preset"
  grep -qx 'enable bluetooth.service' "$p"
  ! grep -qE 'joycond' "$p" || false
  ! grep -qE 'joycond' "$SETTINGS/bass-settings.install" || false
  grep -q 'preset .*bluetooth.service' "$SETTINGS/bass-settings.install"
  # bluez on Arch is only D-Bus activatable once bluetooth.service is enabled
  # (dbus-org.bluez.service alias), so it must be enabled, not left to the applet
  C="$BASS_REPO_DIR/iso/airootfs/etc/calamares/modules/services-systemd-bass.conf"
  grep -A2 'name: "bluetooth"' "$C" | grep -q 'action: "enable"'
  ! grep -q joycond "$C" || false
  R="$BASS_REPO_DIR/tests/iso/install-replay.sh"
  grep -E 'systemctl enable' "$R" | grep -qw bluetooth
  ! grep -E 'systemctl enable' "$R" | grep -q joycond || false
  grep -E '^depends=' "$SETTINGS/PKGBUILD" | grep -q "'bluez'"
  grep -E '^depends=' "$SETTINGS/PKGBUILD" | grep -q "'joycond-git'"
  [ ! -e "$BR/systemd" ]
  ! grep -rq 'joycond' "$BR/files.manifest" || false
}

# ---- ultrawide: VRR -----------------------------------------------------------------------

@test "no kwinrc VRR key is shipped (VRR is per-output in Plasma 6)" {
  ! awk '!/^#/ && NF {print $2}' "$MAN" | grep -q 'kwinrc' || false
}

@test "VRR first-login script sets automatic on enabled outputs once" {
  s="$BR/libexec/bass-vrr-default"
  [ "$(manifest_dest libexec/bass-vrr-default)" = /usr/lib/bass-branding/bass-vrr-default ]
  [ "$(manifest_dest autostart/bass-vrr-default.desktop)" = /etc/xdg/autostart/bass-vrr-default.desktop ]
  grep -qx 'Exec=/usr/lib/bass-branding/bass-vrr-default' "$BR/autostart/bass-vrr-default.desktop"
  mkdir -p "$BASS_ROOT/bin" "$BASS_ROOT/state"
  cp "$BASS_REPO_DIR/tests/stubs/systemctl" "$BASS_ROOT/bin/kscreen-doctor"
  cat >"$BASS_ROOT/bin/kscreen-doctor" <<'STUB'
#!/usr/bin/env bash
printf 'kscreen-doctor %s\n' "$*" >>"$BASS_TEST_LOG"
if [ "$1" = "-j" ]; then
  echo '{"outputs":[{"name":"DP-1","enabled":true},{"name":"HDMI-A-1","enabled":true},{"name":"DP-2","enabled":false}]}'
fi
STUB
  chmod +x "$BASS_ROOT/bin/kscreen-doctor"
  export PATH="$BASS_ROOT/bin:$PATH"
  run env XDG_STATE_HOME="$BASS_ROOT/state" BASS_VRR_RETRIES=1 "$s"
  [ "$status" -eq 0 ]
  assert_called "kscreen-doctor output.DP-1.vrrpolicy.automatic"
  assert_called "kscreen-doctor output.HDMI-A-1.vrrpolicy.automatic"
  ! grep -q 'DP-2' <(grep vrrpolicy "$BASS_TEST_LOG") || false
  [ -e "$BASS_ROOT/state/bass/vrr-default-done" ]
  # second login: the owner's later choice is left alone
  : >"$BASS_TEST_LOG"
  run env XDG_STATE_HOME="$BASS_ROOT/state" BASS_VRR_RETRIES=1 "$s"
  [ "$status" -eq 0 ]
  [ ! -s "$BASS_TEST_LOG" ]
}

@test "first login also sets best refresh rate and primary screen via bass-display when present" {
  s="$BR/libexec/bass-vrr-default"
  grep -q 'BASS_DISPLAY_HELPER:-/usr/lib/bass/bass-display' "$s"
  mkdir -p "$BASS_ROOT/bin" "$BASS_ROOT/state"
  cat >"$BASS_ROOT/bin/kscreen-doctor" <<STUB
#!/usr/bin/env bash
printf 'kscreen-doctor %s\\n' "\$*" >>"$BASS_TEST_LOG"
[ "\$1" = "-j" ] && cat "$BASS_REPO_DIR/tests/stubs/fixtures/kscreen-start60.json"
exit 0
STUB
  chmod +x "$BASS_ROOT/bin/kscreen-doctor"
  run env PATH="$BASS_ROOT/bin:$PATH" XDG_STATE_HOME="$BASS_ROOT/state" BASS_VRR_RETRIES=1 \
    BASS_DISPLAY_HELPER="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-display" "$s"
  [ "$status" -eq 0 ]
  assert_called "kscreen-doctor output.DP-1.vrrpolicy.automatic"
  assert_called "kscreen-doctor output.DP-1.mode.3 output.DP-1.vrrpolicy.automatic output.DP-1.priority.1 output.HDMI-A-1.mode.11"
  [ -e "$BASS_ROOT/state/bass/vrr-default-done" ]
}

@test "first login without bass-display keeps the VRR-only behaviour" {
  s="$BR/libexec/bass-vrr-default"
  mkdir -p "$BASS_ROOT/bin" "$BASS_ROOT/state"
  cat >"$BASS_ROOT/bin/kscreen-doctor" <<'STUB'
#!/usr/bin/env bash
printf 'kscreen-doctor %s\n' "$*" >>"$BASS_TEST_LOG"
[ "$1" = "-j" ] && echo '{"outputs":[{"name":"DP-1","enabled":true}]}'
exit 0
STUB
  chmod +x "$BASS_ROOT/bin/kscreen-doctor"
  run env PATH="$BASS_ROOT/bin:$PATH" XDG_STATE_HOME="$BASS_ROOT/state" BASS_VRR_RETRIES=1 \
    BASS_DISPLAY_HELPER="$BASS_ROOT/missing" "$s"
  [ "$status" -eq 0 ]
  assert_called "kscreen-doctor output.DP-1.vrrpolicy.automatic"
  [ "$(grep -c '^kscreen-doctor output' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "VRR script does not mark done when every set call fails" {
  s="$BR/libexec/bass-vrr-default"
  mkdir -p "$BASS_ROOT/bin" "$BASS_ROOT/state"
  cat >"$BASS_ROOT/bin/kscreen-doctor" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = "-j" ]; then echo '{"outputs":[{"name":"DP-1","enabled":true}]}'; exit 0; fi
exit 1
STUB
  chmod +x "$BASS_ROOT/bin/kscreen-doctor"
  run env PATH="$BASS_ROOT/bin:$PATH" XDG_STATE_HOME="$BASS_ROOT/state" BASS_VRR_RETRIES=1 BASS_VRR_DELAY=0 "$s"
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/state/bass/vrr-default-done" ]
}

@test "VRR script exits 0 and does not mark done when kscreen-doctor is unavailable" {
  s="$BR/libexec/bass-vrr-default"
  mkdir -p "$BASS_ROOT/bin" "$BASS_ROOT/state"
  printf '#!/bin/sh\nexit 1\n' >"$BASS_ROOT/bin/kscreen-doctor"
  chmod +x "$BASS_ROOT/bin/kscreen-doctor"
  run env PATH="$BASS_ROOT/bin:$PATH" XDG_STATE_HOME="$BASS_ROOT/state" BASS_VRR_RETRIES=1 BASS_VRR_DELAY=0 "$s"
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/state/bass/vrr-default-done" ]
}

# ---- scripts lint ---------------------------------------------------------------------------

@test "branding shell scripts pass shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BR/libalpm/scripts/bass-branding" "$BR/libexec/bass-vrr-default" "$BR/bass-branding.install"
}

# ---- CI file-conflict check ---------------------------------------------------------------

make_pkg() { # make_pkg <name> <file...>: a fake package tarball in $BASS_ROOT/pkgs,
  # with directory entries, .MTREE and .PKGINFO like a real one
  local name="$1"; shift
  local d f top; d="$(mktemp -d)"
  printf 'pkgname = %s\n' "$name" >"$d/.PKGINFO"
  local pv; for pv in ${PROVIDES:-}; do printf 'provides = %s\n' "$pv" >>"$d/.PKGINFO"; done
  local dep; for dep in ${DEPENDS:-}; do printf 'depend = %s\n' "$dep" >>"$d/.PKGINFO"; done
  echo mtree >"$d/.MTREE"
  for f in "$@"; do mkdir -p "$d/$(dirname "$f")"; echo x >"$d/$f"; done
  mkdir -p "$BASS_ROOT/pkgs"
  top="$(printf '%s\n' "$@" | cut -d/ -f1 | sort -u)"
  # shellcheck disable=SC2086
  (cd "$d" && tar -cf "$BASS_ROOT/pkgs/$name-1.0-1-any.pkg.tar.zst" .PKGINFO .MTREE $top)
  rm -rf "$d"
}

conflict_env() { # fake pacman: --config must not contain [bass-local]; -Fy makes a .files db;
  # -F --machinereadable -- <paths> answers from $BASS_ROOT/owners ("<path> <owner>")
  mkdir -p "$BASS_ROOT/bin" "$BASS_ROOT/sync"
  printf '[options]\nHoldPkg = pacman\n\n[core]\nInclude = /x\n\n[bass-local]\nServer = file:///out\n\n[extra]\nInclude = /x\n' >"$BASS_ROOT/pacman.conf"
  export BASS_PACMAN_CONF="$BASS_ROOT/pacman.conf" BASS_PACMAN_SYNC_DIR="$BASS_ROOT/sync"
  cat >"$BASS_ROOT/bin/pacman" <<'STUB'
#!/usr/bin/env bash
[ "$1" = "--config" ] || { echo "pacman called without --config" >&2; exit 9; }
if grep -q 'bass-local' "$2"; then echo "bass-local still in config" >&2; exit 9; fi
shift 2
if [ "$1" = "-Fy" ]; then [ -e "$BASS_ROOT/no-files-db" ] || : >"$BASS_ROOT/sync/core.files"; exit 0; fi
if [ "$1" = "-Sp" ]; then # resolved install set: $BASS_ROOT/installset, else every owner
  for a in "$@"; do [ -e "$BASS_ROOT/unknown-$a" ] && { echo "error: target not found: $a" >&2; exit 1; }; done
  if [ -e "$BASS_ROOT/installset" ]; then cat "$BASS_ROOT/installset"; else awk '{print $2}' "$BASS_ROOT/owners"; fi
  exit 0
fi
[ -e "$BASS_ROOT/pacman-fail" ] && { echo "boom" >&2; exit 2; }
shift 3   # -F --machinereadable --
n=0
for p in "$@"; do
  echo "$p" >>"$BASS_ROOT/queried"
  o="$(awk -v p="$p" '$1==p {print $2}' "$BASS_ROOT/owners")"
  [ -n "$o" ] && { printf 'extra\0%s\0%s\0%s\n' "$o" 1.0-1 "${p#/}"; n=1; }
done
[ -n "${n:-}" ] && exit 0 || exit 1
STUB
  chmod +x "$BASS_ROOT/bin/pacman"
  : >"$BASS_ROOT/owners"
  printf 'plasma-meta\n' >"$BASS_ROOT/install.list"
  export BASS_INSTALL_LIST="$BASS_ROOT/install.list"
}

run_conflicts() { run env PATH="$BASS_ROOT/bin:$PATH" "$BASS_REPO_DIR/scripts/ci-check-conflicts.sh" "$BASS_ROOT/pkgs"; }

@test "conflict check passes when no other package owns a Bass file" {
  conflict_env
  make_pkg bass-branding etc/xdg/kdeglobals etc/skel/.zshrc
  run_conflicts
  [ "$status" -eq 0 ]
}

@test "conflict check names the offending file and owner and exits 1" {
  conflict_env
  make_pkg bass-branding etc/xdg/kdeglobals etc/skel/.zshrc
  echo '/etc/skel/.zshrc some-other-pkg' >"$BASS_ROOT/owners"
  run_conflicts
  [ "$status" -eq 1 ]
  [[ "$output" == *"file conflict: /etc/skel/.zshrc in bass-branding is owned by some-other-pkg"* ]]
}

@test "conflict check ignores owners a Bass install never pulls in" {
  conflict_env
  make_pkg bass-branding etc/skel/.zshrc
  echo '/etc/skel/.zshrc grml-zsh-config' >"$BASS_ROOT/owners"
  printf 'plasma-meta\nzsh\n' >"$BASS_ROOT/installset"
  run_conflicts
  [ "$status" -eq 0 ]
}

@test "conflict check allows files owned by another package built here" {
  conflict_env
  make_pkg bass-branding etc/xdg/foo
  make_pkg bass-extra usr/bin/x
  echo '/etc/xdg/foo bass-extra' >"$BASS_ROOT/owners"
  run_conflicts
  [ "$status" -eq 0 ]
}

@test "conflict check queries absolute file paths only (no dirs, .MTREE, .PKGINFO)" {
  conflict_env
  make_pkg bass-branding etc/xdg/kdeglobals usr/share/bass/os-release
  run_conflicts
  [ "$status" -eq 0 ]
  [ "$(sort "$BASS_ROOT/queried")" = "$(printf '%s\n' /etc/xdg/kdeglobals /usr/share/bass/os-release | sort)" ]
}

@test "conflict check fails loudly on real pacman -F errors and a missing files db" {
  conflict_env
  make_pkg bass-branding etc/xdg/kdeglobals
  : >"$BASS_ROOT/pacman-fail"
  run_conflicts
  [ "$status" -eq 1 ]
  [[ "$output" == *"pacman -F failed"* ]]
  rm "$BASS_ROOT/pacman-fail"
  rm -f "$BASS_ROOT"/sync/*.files
  : >"$BASS_ROOT/no-files-db"
  run_conflicts
  [ "$status" -eq 1 ]
  [[ "$output" == *".files databases"* ]]
}

@test "conflict check fails when no files are collected or pacman -F exits 1 with stderr" {
  conflict_env
  make_pkg other-pkg usr/bin/y
  run_conflicts
  [ "$status" -eq 1 ]
  [[ "$output" == *"no files collected"* ]]
  rm -rf "$BASS_ROOT/pkgs"
  make_pkg bass-branding etc/xdg/kdeglobals
  sed -i 's|^\[ -n "\${n:-}" \] \&\& exit 0 \|\| exit 1$|echo "error: database missing" >\&2; exit 1|' "$BASS_ROOT/bin/pacman"
  run_conflicts
  [ "$status" -eq 1 ]
  [[ "$output" == *"pacman -F failed"* ]]
}

@test "conflict check does not ask the repos for names provided by packages built here" {
  conflict_env
  PROVIDES="proton-ge-custom=1:GE_Proton11_18" make_pkg proton-ge-custom-bin usr/share/steam/x
  DEPENDS="proton-ge-custom plasma-meta" make_pkg bass-meta etc/bass-meta-marker
  : >"$BASS_ROOT/unknown-proton-ge-custom"
  run_conflicts
  [ "$status" -eq 0 ]
}

@test "CI build job runs the conflict check after the build" {
  j="$BASS_REPO_DIR/scripts/ci-build-job.sh"
  b="$(grep -n 'ci-build.sh ' "$j" | head -1 | cut -d: -f1)"
  c="$(grep -n 'ci-check-conflicts.sh' "$j" | head -1 | cut -d: -f1)"
  [ -n "$c" ] && [ "$c" -gt "$b" ]
  shellcheck -x "$BASS_REPO_DIR/scripts/ci-check-conflicts.sh"
}

@test "KDE's plasma-welcome is hidden at first login (Bass has its own Welcome app)" {
  f="$SETTINGS/autostart/org.kde.plasma-welcome.desktop"
  grep -qx 'Hidden=true' "$f"
  # a per-user override: /etc/xdg/autostart/org.kde.plasma-welcome.desktop belongs to the plasma-welcome package
  d="$(awk -v s=autostart/org.kde.plasma-welcome.desktop '$1==s {print $2}' "$SETTINGS/files.manifest")"
  [ "$d" = /etc/skel/.config/autostart/org.kde.plasma-welcome.desktop ]
}

# ---- Bass icons (1.3) ----------------------------------------------------------------------

BASS_ICONS="controlcenter welcome boost-on boost-off show-mode fan hear mic game snapshot backup cleanup display voice mouse"

@test "every Bass icon exists, is valid 24x24 SVG and is installed to hicolor/scalable/apps" {
  for n in $BASS_ICONS; do
    f="$BR/icons/bass-$n.svg"
    [ -f "$f" ] || { echo "missing $f" >&2; false; }
    xmllint --noout "$f" || { echo "invalid SVG: $f" >&2; false; }
    grep -q 'viewBox="0 0 24 24"' "$f" || { echo "not 24x24: $f" >&2; false; }
    grep -q 'stroke-width="2"' "$f" || { echo "not 2 px strokes: $f" >&2; false; }
    grep -q 'stroke-linecap="round"' "$f" || { echo "no round caps: $f" >&2; false; }
    [ "$(manifest_dest "icons/bass-$n.svg")" = "/usr/share/icons/hicolor/scalable/apps/bass-$n.svg" ] ||
      { echo "not in manifest: $n" >&2; false; }
    [ "$(awk -v s="icons/bass-$n.svg" '$1==s {print $3}' "$MAN")" = 644 ]
  done
  # nothing in icons/ that is not in the list
  [ "$(ls "$BR/icons" | wc -l)" -eq "$(wc -w <<<"$BASS_ICONS")" ]
}

@test "Bass icons use only the logo's colours: purple #8b5cf6, cyan #22d3ee accent, currentColor, none" {
  for f in "$BR"/icons/bass-*.svg; do
    bad="$(grep -oE '#[0-9A-Fa-f]{3,8}\b' "$f" | grep -viE '^#(8b5cf6|22d3ee)$' || true)"
    [ -z "$bad" ] || { echo "$f: colour $bad" >&2; false; }
    bad="$(grep -oE '(fill|stroke|stop-color|color)="[^"]*"' "$f" | grep -vE '="(#8b5cf6|#22d3ee|currentColor|none)"' || true)"
    [ -z "$bad" ] || { echo "$f: $bad" >&2; false; }
    bad="$(grep -oE '(fill|stroke|color):[^;"]*' "$f" || true)"
    [ -z "$bad" ] || { echo "$f: style colour $bad" >&2; false; }
    ! grep -qE '<(image|text)\b|xlink:href|href=' "$f" || { echo "$f: images, text or links" >&2; false; }
  done
  # cyan is an accent only: the boost-on 'on' state
  [ "$(grep -l '#22d3ee' "$BR"/icons/bass-*.svg | xargs -n1 basename)" = bass-boost-on.svg ]
}

@test "make-icons.py regenerates byte-identical icons" {
  out="$BASS_ROOT/icons"
  run python3 "$BASS_REPO_DIR/scripts/make-icons.py" "$out"
  [ "$status" -eq 0 ]
  diff -r "$BR/icons" "$out"
  run python3 "$BASS_REPO_DIR/scripts/make-icons.py" "$out"
  [ "$status" -eq 0 ]
  diff -r "$BR/icons" "$out"
  # the icon list in this test and in the script agree
  for n in $BASS_ICONS; do grep -q "\"$n\"" "$BASS_REPO_DIR/scripts/make-icons.py"; done
}

@test "Control Center and Welcome launchers use the Bass icons" {
  grep -qx 'Icon=bass-controlcenter' "$BASS_REPO_DIR/packages/bass-controlcenter/org.bass.controlcenter.desktop"
  grep -qx 'Icon=bass-welcome' "$BASS_REPO_DIR/packages/bass-welcome/org.bass.welcome.desktop"
  grep -qx 'Icon=bass-welcome' "$BASS_REPO_DIR/packages/bass-welcome/org.bass.welcome.autostart.desktop"
}

@test "notifications for Bass things use a Bass icon that exists" {
  lib="$BASS_REPO_DIR/packages/bass-cli/lib"
  calls="$(grep -nE '(^|[^-v] )notify-send ' "$lib"/*.sh | grep -vE ':[0-9]+:\s*#' || true)"
  [ -n "$calls" ]
  while IFS= read -r line; do
    icon="$(grep -oE -- '--icon=[^ ]+' <<<"$line" | cut -d= -f2)"
    [[ "$icon" == bass-* ]] || { echo "not a Bass icon: $line" >&2; false; }
    [ -f "$BR/icons/$icon.svg" ] || { echo "no such Bass icon: $icon" >&2; false; }
  done <<<"$calls"
  grep -q -- '--icon=bass-hear' "$lib/audio-hear.sh"
  grep -q -- '--icon=bass-backup' "$lib/backup.sh"
  grep -q -- '--icon=bass-cleanup' "$lib/clean.sh"
}

# ---- shell update script: Boost button for desktops made before 1.3 -------------

UPD_DEST=/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates/bass-boost-launcher.js
OLD_PINS='applications:steam.desktop,applications:app.zen_browser.zen.desktop,applications:vesktop.desktop,applications:org.kde.dolphin.desktop,applications:org.bass.controlcenter.desktop,applications:org.kde.konsole.desktop,applications:grimoire.desktop'

# run_update <launchers>: a 1.2-style bottom panel (kickoff, icontasks with these
# launchers, tray, clock) plus the slim second panel, through the update script.
run_update() {
  local st="$BASS_ROOT/state.json"
  jq -n --arg l "$1" '{panels: [
    {location: "bottom", screen: 0, height: 45, widgets: [
      {plugin: "org.kde.plasma.kickoff", config: {"General/icon": "bass"}},
      {plugin: "org.kde.plasma.icontasks", config: {"General/launchers": $l, "General/showOnlyCurrentScreen": false}},
      {plugin: "org.kde.plasma.systemtray", config: {}},
      {plugin: "org.kde.plasma.digitalclock", config: {}}]},
    {location: "bottom", screen: 1, height: 32, widgets: [
      {plugin: "org.kde.plasma.icontasks", config: {"General/showOnlyCurrentScreen": true}}]}]}' >"$st"
  run node "$HARNESS" "$BR/$(manifest_src "$UPD_DEST")" 2 "$st"
}
pins_of() { jq -r '.panels[0].widgets[] | select(.plugin=="org.kde.plasma.icontasks") | .config["General/launchers"]' <<<"$output"; }

@test "update script is shipped where plasmashell runs update scripts once per user" {
  [ -n "$(manifest_src "$UPD_DEST")" ]
  [ -f "$BR/$(manifest_src "$UPD_DEST")" ]
}

@test "update script adds the Boost button right after the Control Center on a 1.2 desktop" {
  command -v node >/dev/null || skip "node not installed"
  run_update "$OLD_PINS"
  [ "$status" -eq 0 ]
  [ "$(pins_of)" = "$EXPECTED_PINS" ]
  # nothing else changed: the second panel has no launchers
  [ "$(jq -r '.panels[1].widgets[0].config["General/launchers"] // "none"' <<<"$output")" = none ]
  [ "$(jq -r '[.panels[0].widgets[].plugin] | join(",")' <<<"$output")" = org.kde.plasma.kickoff,org.kde.plasma.icontasks,org.kde.plasma.systemtray,org.kde.plasma.digitalclock ]
}

@test "update script does nothing when the button is there or the Control Center is not pinned" {
  command -v node >/dev/null || skip "node not installed"
  run_update "$EXPECTED_PINS"
  [ "$(pins_of)" = "$EXPECTED_PINS" ]
  run_update "applications:org.kde.konsole.desktop,applications:org.bass.boost-toggle.desktop,applications:org.bass.controlcenter.desktop"
  [ "$(pins_of)" = "applications:org.kde.konsole.desktop,applications:org.bass.boost-toggle.desktop,applications:org.bass.controlcenter.desktop" ]
  run_update "applications:steam.desktop,applications:org.kde.konsole.desktop"
  [ "$(pins_of)" = "applications:steam.desktop,applications:org.kde.konsole.desktop" ]
  run_update ""
  [ "$(pins_of)" = "" ]
}

@test "new user: layout then update script gives one Boost button" {
  command -v node >/dev/null || skip "node not installed"
  node "$HARNESS" "$LAYOUT" 2 >"$BASS_ROOT/state.json"
  run node "$HARNESS" "$BR/$(manifest_src "$UPD_DEST")" 2 "$BASS_ROOT/state.json"
  [ "$status" -eq 0 ]
  [ "$(pins_of)" = "$EXPECTED_PINS" ]
}
