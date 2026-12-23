#!/usr/bin/env bash
# bass wallpaper setup|reset|status [--json]|migrate - Wallpaper Engine on the desktop.
# shellcheck shell=bash
#
# Plugin (1.4): wallpaper-engine-kde-plugin-captsilver (packages/aur), plugin id
# com.github.captsilver.wallpaperEngineKde. Bass 1.1-1.3 shipped RainyPixel's
# fork (wallpaper-engine-kde-plugin-git, id com.github.catsout.wallpaperEngineKde);
# `migrate` moves desktops from that id. It plays the owner's Steam Workshop
# Wallpaper Engine subscriptions (Wallpaper Engine stays installed in Steam
# only to download them). The wallpaper is picked in KDE's normal
# "Configure Desktop and Wallpaper" dialog, per monitor.
#
#  setup   For every desktop (monitor): point the plugin at the Steam library
#          that holds the Workshop content, and set PauseMode=5 (pause while
#          any window is fullscreen). (The 1.1-1.3 plugin also paused on
#          GameMode, PauseOnGamemode; the CaptSilver plugin has no such key.)
#          Uses Plasma's own scripting API (qdbus6 ... evaluateScript), so the
#          desktop must be running.
#  reset   The known fix for a scene wallpaper that crashes the desktop: stop
#          plasmashell, switch every desktop using the plugin back to the plain
#          image wallpaper (only the wallpaperplugin= lines change), start it
#          again. Works while plasmashell is crash-looping. Does nothing if no
#          desktop uses the plugin. Desktops still on the old id are moved
#          first (migrate), so their settings are kept for the new plugin.
#  status  {"plugin":true|false,"in_use":true|false} (a desktop on the old id
#          counts as in use)
#  migrate Once per user (1.4), before plasmashell starts (ExecStartPre=- of
#          the plasma-plasmashell.service drop-in bass-wallpaper-migrate.conf):
#          in plasma-org.kde.plasma.desktop-appletsrc, every containment's
#          `wallpaperplugin=<old id>` becomes the new id, and each
#          [Containments][N][Wallpaper][<old id>][General] group's settings
#          that the new plugin knows (_WP_CARRY) are added to the
#          [...][<new id>][General] group, unless that group already has the
#          key. The old groups stay as they were; nothing else is touched.
#          Written to a temp file and moved over the original, so a failure
#          leaves it untouched. Exit 3 (no change) while plasmashell runs: it
#          would write its own copy back. A marker in ~/.local/state/bass
#          makes it run only once, so a setting the owner later sets back to
#          the plugin's default (KConfig then drops the key) is not copied
#          again.

_WP_ID="com.github.captsilver.wallpaperEngineKde"
_WP_OLD_ID="com.github.catsout.wallpaperEngineKde"
_WP_SAFE="org.kde.image"
# Keys of the old plugin's General group that the new one has with the same
# type and meaning (plugin/contents/config/main.xml of RainyPixel f470d34 and
# CaptSilver 4a7d91b; the Common.qml enums for PauseMode, DisplayMode and
# SortMode are identical). Left at the new plugin's defaults: VideoBackend
# (0 was QtMultimedia, no longer installed; the new default is mpv) and the
# keys only the old plugin had: FilterMode, FollowSteamUser, GlobalMode,
# MirrorScene, MpvHwdec, PauseOnGamemode, SceneCachePasses, ShareGpuContext,
# SpanScreens.
_WP_CARRY="BackgroundColor CustomConf DisplayMode FilterStr Fps MouseInput MpvStats MuteAudio
NoRandomWhilePaused PauseBatPercent PauseFilterByScreen PauseMode PauseOnBatPower PerOptChanged
RandomizeWallpaper ResumeTime SortMode Speed SteamLibraryPath SwitchTimer Volume WallpaperSource
WallpaperWorkShopId"

_wp_appletsrc() {
  bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/plasma-org.kde.plasma.desktop-appletsrc"
}

_wp_in_use() {
  local f
  f="$(_wp_appletsrc)"
  [[ -f "$f" ]] && grep -qxE "wallpaperplugin=(${_WP_ID//./\\.}|${_WP_OLD_ID//./\\.})" "$f"
}

_wp_migrate_marker() {
  bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/wallpaper-captsilver-migrated"
}

# _wp_migrate_awk <appletsrc>: print the migrated file on stdout and
# "moved <n>" on fd 3. Two passes over the same file: the first notes which
# containments already have a new-id General group and which keys it holds.
_wp_migrate_awk() {
  awk -v old="$_WP_OLD_ID" -v new="$_WP_ID" -v carry="$_WP_CARRY" '
    function cont(h,   m) {   # "[Containments][N]..." -> N, else ""
      if (match(h, /^\[Containments\]\[[0-9]+\]/)) {
        m = substr(h, 16, RLENGTH - 16)
        return m
      }
      return ""
    }
    function key(line,   k) {   # "WallpaperSource[$e]=..." -> WallpaperSource
      k = line
      sub(/=.*/, "", k)
      gsub(/^[ \t]+|[ \t]+$/, "", k)
      # KConfig flags such as [$e] (Path entries are written with it); the
      # line itself is copied as it is, flag and unexpanded $HOME included
      while (k ~ /\[\$[a-zA-Z]+\]$/) sub(/\[\$[a-zA-Z]+\]$/, "", k)
      return k
    }
    function flush(   k, n, i) {
      # leaving a group: add what it is owed, before the blank lines after it
      if (grp_old != "" && !(grp_old in hasnew) && nadd[grp_old] > 0) {
        printf "\n[Containments][%s][Wallpaper][%s][General]\n", grp_old, new
        for (i = 1; i <= nadd[grp_old]; i++) print add[grp_old, i]
        nadd[grp_old] = 0
      }
      if (grp_new != "" && nadd[grp_new] > 0) {
        for (i = 1; i <= nadd[grp_new]; i++) print add[grp_new, i]
        nadd[grp_new] = 0
      }
      for (i = 1; i <= nblank; i++) print ""
      nblank = 0
    }
    BEGIN {
      n = split(carry, c, /[ \n]+/)
      for (i = 1; i <= n; i++) if (c[i] != "") carries[c[i]] = 1
      oldg = "][Wallpaper][" old "][General]"
      newg = "][Wallpaper][" new "][General]"
    }
    FNR == NR {
      if ($0 ~ /^\[/) {
        k = cont($0); innew = ""; inold = ""
        if (k != "" && $0 == "[Containments][" k newg) { hasnew[k] = 1; innew = k }
        else if (k != "" && $0 == "[Containments][" k oldg) inold = k
        next
      }
      if (innew != "" && index($0, "=")) newkey[innew, key($0)] = 1
      if (inold != "" && index($0, "=") && (key($0) in carries)) {
        oldline[inold, ++nold[inold]] = $0
      }
      next
    }
    FNR == 1 {
      # what each containment is owed: carried keys its new group lacks
      for (kk in nold) {
        for (i = 1; i <= nold[kk]; i++) {
          l = oldline[kk, i]
          if (!((kk, key(l)) in newkey)) add[kk, ++nadd[kk]] = l
        }
      }
    }
    /^\[/ {
      flush()
      k = cont($0); grp_old = ""; grp_new = ""; grp_cont = ""
      if (k != "" && $0 == "[Containments][" k "]") grp_cont = k
      else if (k != "" && $0 == "[Containments][" k oldg) grp_old = k
      else if (k != "" && $0 == "[Containments][" k newg) grp_new = k
      print
      next
    }
    /^[ \t]*$/ { nblank++; next }
    {
      for (i = 1; i <= nblank; i++) print ""
      nblank = 0
      if (grp_cont != "" && $0 == "wallpaperplugin=" old) {
        print "wallpaperplugin=" new
        moved++
        next
      }
      print
    }
    END {
      flush()
      printf "moved %d\n", moved + 0 > "/dev/fd/3"
    }
  ' "$1" "$1"
}

# _wp_migrate: 0 done or nothing to do (marker written), 3 plasmashell is
# running, 1 could not write (file untouched). Prints one line if it changed
# the file.
_wp_migrate() {
  local f mk tmp info moved
  mk="$(_wp_migrate_marker)"
  [[ -e "$mk" ]] && return 0
  f="$(_wp_appletsrc)"
  [[ -L "$f" ]] && f="$(readlink -f "$f")" # a dotfiles link: edit what it points to
  if [[ -f "$f" ]] && grep -qF "$_WP_OLD_ID" "$f"; then
    if pgrep -u "$(id -u)" -x plasmashell >/dev/null 2>&1; then
      echo "bass wallpaper: the desktop is running; the move to the new Wallpaper Engine plugin happens at the next login" >&2
      return 3
    fi
    tmp="$(mktemp "$f.XXXXXX")" || { echo "bass wallpaper: cannot write next to $f" >&2; return 1; }
    if ! info="$(_wp_migrate_awk "$f" 3>&1 >"$tmp")" ||
      ! chmod --reference="$f" "$tmp" 2>/dev/null; then
      rm -f "$tmp"
      echo "bass wallpaper: could not move desktops to the new plugin; $f left as it was" >&2
      return 1
    fi
    if cmp -s "$f" "$tmp"; then
      rm -f "$tmp"
    elif ! mv -f "$tmp" "$f" 2>/dev/null; then
      rm -f "$tmp"
      echo "bass wallpaper: could not move desktops to the new plugin; $f left as it was" >&2
      return 1
    else
      moved="${info#moved }"
      echo "Wallpaper Engine: ${moved:-0} desktop(s) moved to the new plugin; saved settings kept."
    fi
  fi
  mkdir -p "${mk%/*}" 2>/dev/null && echo "1.4" >"$mk" 2>/dev/null
  return 0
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
  d.reloadConfig();
});"
  command -v qdbus6 >/dev/null 2>&1 || bass_die 3 "qdbus6 not found"
  qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$js" >/dev/null ||
    bass_die 3 "the desktop is not running; log in to Plasma and try again"
  echo "Wallpaper Engine: library $lib; pauses while a game or any window is fullscreen."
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
  _wp_migrate || true
  [[ -L "$f" ]] && f="$(readlink -f "$f")" # a dotfiles link: edit what it points to
  tmp="$(mktemp "$f.XXXXXX")" || bass_die 1 "cannot write next to $f"
  if ! { sed -E "s/^wallpaperplugin=(${_WP_ID//./\\.}|${_WP_OLD_ID//./\\.})\$/wallpaperplugin=$_WP_SAFE/" "$f" >"$tmp" &&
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
    migrate) _wp_migrate ;;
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
      echo "Usage: bass wallpaper setup | reset | status [--json] | migrate" >&2
      return 2
      ;;
  esac
}
