#!/usr/bin/env bash
# bass wallpaper setup|reset|status [--json] - Wallpaper Engine on the desktop.
# shellcheck shell=bash
#
# Plugin: wallpaper-engine-kde-plugin-git (packages/aur), plugin id
# com.github.catsout.wallpaperEngineKde. It plays the owner's Steam Workshop
# Wallpaper Engine subscriptions (Wallpaper Engine stays installed in Steam
# only to download them). The wallpaper is picked in KDE's normal
# "Configure Desktop and Wallpaper" dialog, per monitor.
#
#  setup   For every desktop (monitor): point the plugin at the Steam library
#          that holds the Workshop content, and set PauseMode=5 (pause while
#          any window is fullscreen) and PauseOnGamemode=true. Bass Boost holds
#          GameMode on, so the wallpaper also pauses for the whole Boost.
#          Uses Plasma's own scripting API (qdbus6 ... evaluateScript), so the
#          desktop must be running.
#  reset   The known fix for a scene wallpaper that crashes the desktop: stop
#          plasmashell, switch every desktop using the plugin back to the plain
#          image wallpaper (only the wallpaperplugin= lines change), start it
#          again. Works while plasmashell is crash-looping. Does nothing if no
#          desktop uses the plugin.
#  status  {"plugin":true|false,"in_use":true|false}

_WP_ID="com.github.catsout.wallpaperEngineKde"
_WP_SAFE="org.kde.image"

_wp_appletsrc() {
  bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/plasma-org.kde.plasma.desktop-appletsrc"
}

_wp_in_use() {
  local f
  f="$(_wp_appletsrc)"
  [[ -f "$f" ]] && grep -qx "wallpaperplugin=$_WP_ID" "$f"
}

_wp_installed() {
  [[ -d "$(bass_path "/usr/share/plasma/wallpapers/$_WP_ID")" ]]
}

# _wp_steam_library: print the Steam library to use (the one holding Wallpaper
# Engine's Workshop folder, else the main Steam folder); fail if no Steam.
_wp_steam_library() {
  local roots=() r vdf p first=""
  for r in "${XDG_DATA_HOME:-$HOME/.local/share}/Steam" "$HOME/.steam/steam"; do
    [[ -d "$(bass_path "$r")/steamapps" ]] && roots+=("$r")
  done
  ((${#roots[@]})) || return 1
  first="${roots[0]}"
  vdf="$(bass_path "$first")/steamapps/libraryfolders.vdf"
  if [[ -f "$vdf" ]]; then
    while IFS= read -r p; do
      roots+=("$p")
    done < <(sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$vdf")
  fi
  for r in "${roots[@]}"; do
    if [[ -d "$(bass_path "$r")/steamapps/workshop/content/431960" ]]; then
      printf '%s\n' "$r"
      return 0
    fi
  done
  printf '%s\n' "$first"
}

_wp_setup() {
  local lib js
  _wp_installed || bass_die 3 "the Wallpaper Engine plugin is not installed"
  lib="$(_wp_steam_library)" || bass_die 3 "Steam is not set up yet: install Steam and Wallpaper Engine first"
  if [[ "$lib" == *[\"\\$'\n']* ]]; then
    bass_die 1 "the Steam library path has characters I will not pass on: $lib"
  fi
  js="desktops().forEach(function (d) {
  d.currentConfigGroup = [\"Wallpaper\", \"$_WP_ID\", \"General\"];
  d.writeConfig(\"SteamLibraryPath\", \"$lib\");
  d.writeConfig(\"PauseMode\", 5);
  d.writeConfig(\"PauseOnGamemode\", true);
  d.reloadConfig();
});"
  command -v qdbus6 >/dev/null 2>&1 || bass_die 3 "qdbus6 not found"
  qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$js" >/dev/null ||
    bass_die 3 "the desktop is not running; log in to Plasma and try again"
  echo "Wallpaper Engine: library $lib; pauses in fullscreen games and while Bass Boost is on."
  echo "Pick a wallpaper: right-click the desktop > Configure Desktop and Wallpaper > Wallpaper type: Wallpaper Engine."
}

_wp_reset() {
  local f tmp
  f="$(_wp_appletsrc)"
  if ! _wp_in_use; then
    echo "No desktop uses Wallpaper Engine; nothing to reset."
    return 0
  fi
  systemctl --user stop plasma-plasmashell.service 2>/dev/null || true
  tmp="$(mktemp "$f.XXXXXX")" || bass_die 1 "cannot write next to $f"
  if ! { sed "s/^wallpaperplugin=${_WP_ID//./\\.}\$/wallpaperplugin=$_WP_SAFE/" "$f" >"$tmp" &&
    chmod --reference="$f" "$tmp" && mv -f "$tmp" "$f"; }; then
    rm -f "$tmp"
    systemctl --user start plasma-plasmashell.service 2>/dev/null || true
    bass_die 1 "could not rewrite $f"
  fi
  systemctl --user start plasma-plasmashell.service 2>/dev/null ||
    echo "Start the desktop again with: systemctl --user start plasma-plasmashell.service" >&2
  echo "Wallpaper reset to the Bass image. Your Wallpaper Engine settings are kept; pick another wallpaper any time."
}

bass_wallpaper_main() {
  local action="" json=0 a plugin=false in_use=false
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    setup) _wp_setup ;;
    reset) _wp_reset ;;
    status)
      _wp_installed && plugin=true
      _wp_in_use && in_use=true
      if ((json)); then
        bass_json plugin "$plugin" in_use "$in_use"
      else
        echo "Wallpaper Engine plugin: $plugin"
        echo "In use: $in_use"
      fi
      ;;
    *)
      echo "Usage: bass wallpaper setup | reset | status [--json]" >&2
      return 2
      ;;
  esac
}
