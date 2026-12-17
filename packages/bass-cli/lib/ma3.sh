#!/usr/bin/env bash
# bass ma3 install <installer.exe> | launch | status [--json] - grandMA3 onPC
# under Wine, for programming at home. Best effort: MA3 is Windows-only
# software and no public report confirms 2.4.2.2 under Wine (spec, "MA3").
# shellcheck shell=bash
#
# --- Winetricks components (one list, edit here) ---------------------------
# Applied once, in this order, when the prefix is created. UNTESTED ON
# HARDWARE: the owner skipped the Wine test, so this is a reasoned starting
# point, not a verified recipe. What is known:
#  - MA3 onPC officially needs Windows 10/11 (so `win10`: winetricks sets the
#    Windows version the installer and program see), administrator rights
#    (Wine always runs as an admin user) and OpenGL 4.1 (the RTX 4070 on the
#    native NVIDIA driver provides it; no DXVK/d3d components are needed).
#    Source: grandMA3 User Manual, "onPC Windows installation"
#    https://help2.malighting.com/Page/grandMA3/onpc_windows_installation/en/1.9
#  - `vcrun2022`: MA3 is a native C++ program built with current Visual C++
#    runtimes; the installer normally ships the redistributable, but under
#    Wine its own install of it is the step most likely to fail, so it is
#    installed from winetricks first. `corefonts`: the UI/installer use common
#    MS fonts and Wine has none by default.
#  - Earlier MA3 versions broke in Wine's signature check: 1.9.2.2 page-faults
#    at startup in wintrust (WineHQ bug 54836, Wine 8.5; 1.8.8.2 worked).
#    https://bugs.winehq.org/show_bug.cgi?id=54836 . Nothing here fixes that;
#    if 2.4.2.2 hits it, the spec's fallback applies (Windows partition or
#    another machine). Older MA reports: WineHQ bugs 44354 and 45809.
# Add components here if the first hardware attempt shows the need (e.g.
# `dotnet48`, `d3dcompiler_47`); each is one more word in this array.
BASS_MA3_WINETRICKS=(win10 corefonts vcrun2022)
# ---------------------------------------------------------------------------
#
# Isolation (spec "Wine/MA3 isolation"): Wine normally maps the whole
# filesystem as Z: and links the Windows shell folders (Desktop, Documents,
# Downloads, Music, Pictures, Videos under drive_c/users/<user>/) to the host
# home. The prefix here has no z: drive and those folders are real, empty
# directories; the only host folder it sees is ~/Shows, as S:. Wine recreates
# z: and the links whenever it updates a prefix (wineboot -u), so launch runs
# the update first, then _ma3_drives, then starts MA3 (and cleans up again
# after MA3 exits). MA3 keeps its show data under ProgramData
# (gma3_library), not Documents, so Documents is not pointed at ~/Shows;
# save/import shows on S:. Since Bass 1.2 MA3 also runs inside a bubblewrap
# sandbox (_ma3_sandbox): the system is read-only and the home folder is an
# empty, throw-away one with only the prefix and ~/Shows in it, so even code
# that ignores Wine's drives cannot read ~/Documents, ~/.ssh, browser data and
# so on. MA3_SANDBOX=off in ~/.config/bass/bass.conf runs it without the
# sandbox (for troubleshooting). Only install MA3 from official sources.
#
# Networking: MA3 is used for programming only (no live output, no MA USB
# hardware), so no firewall ports are opened for it. No firewall rule.
#
# Layout (XDG_DATA_HOME, default ~/.local/share):
#   bass/ma3          the Wine prefix (win64)
#   bass/ma3.state    version=<x.y.z.w> and exe=<path under drive_c> after install
# The winetricks step runs BEFORE z: is removed, because some verbs need it
# while they download and install; z: is removed before MA3's own installer.

_ma3_data() { printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}/bass"; }

# _ma3_prefix [real]: prefix path; "real" form has no BASS_ROOT (for display).
_ma3_prefix() { printf '%s\n' "$(_ma3_data)/ma3"; }

_ma3_state() { bass_path "$(_ma3_data)/ma3.state"; }

_ma3_state_get() {
  local f line
  f="$(_ma3_state)"
  [[ -f "$f" ]] || return 0
  while IFS= read -r line; do
    [[ "$line" == "$1="* ]] && printf '%s\n' "${line#*=}"
  done <"$f"
  return 0
}

# _ma3_env: wine environment for every call. winemenubuilder is disabled so
# the installer does not drop menu entries or file associations on the host.
_ma3_env() {
  export WINEPREFIX WINEARCH=win64
  export WINEDLLOVERRIDES="winemenubuilder.exe=d"
  WINEPREFIX="$(bass_path "$(_ma3_prefix)")"
}

# _ma3_drives: no z:, shell folders are real empty dirs (not links into
# $HOME), S: -> ~/Shows (created). Idempotent.
_ma3_drives() {
  local dd shows u d
  dd="$WINEPREFIX/dosdevices"
  shows="$(bass_path "$HOME/Shows")"
  mkdir -p "$dd" "$shows" || return 1
  rm -f "$dd/z:" "$dd/z::"
  ln -sfn "$shows" "$dd/s:"
  for u in "$WINEPREFIX"/drive_c/users/*/; do
    [[ -d "$u" ]] || continue
    for d in Desktop Documents Downloads Music Pictures Videos Templates \
      "My Documents" "My Music" "My Pictures" "My Videos"; do
      if [[ -L "${u}${d}" ]]; then
        rm -f "${u}${d}" && mkdir -p "${u}${d}" || return 1
      fi
    done
  done
}

# _ma3_find_exe: print the unix path of the installed grandMA3 program, if any.
_ma3_find_exe() {
  local c="$WINEPREFIX/drive_c" over f
  over="$(bass_conf_get MA3_EXE)"
  if [[ -n "$over" && -f "$c/$over" ]]; then
    printf '%s\n' "$c/$over"
    return 0
  fi
  for f in 'grandMA3.exe' 'grandMA3*.exe'; do
    over="$(find "$c" -type f -iname "$f" ! -ipath '*/bass-install/*' ! -iname 'unins*' 2>/dev/null |
      sort -V | tail -n 1)"
    if [[ -n "$over" ]]; then
      printf '%s\n' "$over"
      return 0
    fi
  done
  return 1
}

# bass_ma3_running: exit 0 if grandMA3 is running (used by `bass voice
# shutdown`, which must never shut down over an unsaved show). Refusing is the
# safe direction, so any one of these counts:
#  - `bass ma3 launch` holds $XDG_RUNTIME_DIR/bass/ma3.lock (it lives as long as
#    MA3 and its wineserver do);
#  - a process of the owner's runs with WINEPREFIX=<the MA3 prefix> (its
#    /proc/<pid>/environ: every Wine process of the prefix, whatever its name);
#  - a process named like the MA3 program. Wine names each
# Windows process after its .exe (the /proc comm, 15 characters at most), so
# this looks for the program installed in the MA3 prefix (ma3.state exe=, else
# what _ma3_find_exe finds there) and for the default grandMA3.exe, whichever
# prefix it runs from (an MA3 started outside Bass counts too). It also sees MA3
# inside the bubblewrap sandbox: that only has its own PID namespace, and the
# host still lists the process. In case a Wine build leaves the name at its
# loader's, the command line (which Wine sets to the Windows path of the .exe)
# is checked too, ignoring case as Windows does.
bass_ma3_running() {
  local rel exe n uid re c i lock prefix
  local -a names=(grandMA3.exe)
  lock="$(_ma3_lock)"
  if [[ -e "$lock" ]] && ! flock -n "$lock" true 2>/dev/null; then
    return 0
  fi
  prefix="$(bass_path "$(_ma3_prefix)")"
  # NUL-separated environ. -q: exit 0 on a match even though other files
  # failed (root's 0400 environ files, pids gone mid-scan), which without -q
  # make grep exit 2 whatever matched.
  if grep -s -q -z -x -F -e "WINEPREFIX=$prefix" -e "WINEPREFIX=$prefix/" \
    "$(bass_path /proc)"/[0-9]*/environ 2>/dev/null; then
    return 0
  fi
  rel="$(_ma3_state_get exe)"
  if [[ -z "$rel" ]]; then
    exe="$(WINEPREFIX="$(bass_path "$(_ma3_prefix)")" _ma3_find_exe 2>/dev/null)" && rel="$exe"
  fi
  [[ -n "$rel" && "${rel##*/}" != grandMA3.exe ]] && names+=("${rel##*/}")
  uid="$(id -u)"
  for n in "${names[@]}"; do
    pgrep -u "$uid" -x "${n:0:15}" >/dev/null 2>&1 && return 0
    # the name as a literal in an extended regex (each non-alphanumeric
    # character in [ ], ^ escaped), after a \ or / or at the start
    re=""
    for ((i = 0; i < ${#n}; i++)); do
      c="${n:i:1}"
      if [[ "$c" == [[:alnum:]] ]]; then re+="$c"; elif [[ "$c" == "^" ]]; then re+='\^'; else re+="[$c]"; fi
    done
    pgrep -u "$uid" -i -f "(^|/|\\\\)$re( |\$)" >/dev/null 2>&1 && return 0
  done
  return 1
}

_ma3_installed() {
  local exe
  exe="$(_ma3_state_get exe)"
  [[ -n "$exe" && -f "$(bass_path "$(_ma3_prefix)")/drive_c/$exe" ]]
}

_ma3_install() {
  local inst="${1:-}" name ver exe rel dir sf
  [[ -n "$inst" ]] || bass_die 2 "usage: bass ma3 install <grandMA3 installer.exe>"
  [[ "${inst,,}" == *.exe ]] || bass_die 2 "not a Windows installer (.exe): $inst"
  [[ -f "$inst" ]] || bass_die 2 "installer file not found: $inst"
  command -v wine >/dev/null 2>&1 || bass_die 3 "wine is not installed (package wine-staging)"
  command -v winetricks >/dev/null 2>&1 || bass_die 3 "winetricks is not installed"
  if ! wine --version 2>/dev/null | grep -qi staging; then
    echo "bass ma3: warning: wine is not the Staging build (package wine-staging)" >&2
  fi
  _ma3_env
  name="$(basename "$inst")"
  mkdir -p "$WINEPREFIX" || bass_die 1 "cannot create $WINEPREFIX"
  echo "Creating the grandMA3 Wine prefix (64-bit) ..."
  wine wineboot --init || bass_die 1 "could not create the Wine prefix"
  echo "Installing Windows components: ${BASS_MA3_WINETRICKS[*]} ..."
  winetricks -q "${BASS_MA3_WINETRICKS[@]}" || bass_die 1 "winetricks failed (${BASS_MA3_WINETRICKS[*]})"
  _ma3_drives || bass_die 1 "could not set up the S: drive"

  # Copy the installer into the prefix: with no z: drive Wine cannot see it
  # where it lies.
  dir="$WINEPREFIX/drive_c/bass-install"
  { mkdir -p "$dir" && cp -- "$inst" "$dir/$name"; } || bass_die 1 "could not copy the installer"
  echo "Running the grandMA3 installer ..."
  wine "C:\\bass-install\\$name" || echo "bass ma3: the installer reported an error" >&2
  command -v wineserver >/dev/null 2>&1 && wineserver -w
  rm -rf "$dir"

  exe="$(_ma3_find_exe)" ||
    bass_die 1 "grandMA3 was not found in the prefix after the installer finished"
  rel="${exe#"$WINEPREFIX/drive_c/"}"
  ver="$(grep -oE '[0-9]+(\.[0-9]+){2,3}' <<<"$name" | head -n 1)"
  [[ -n "$ver" ]] || ver="$(grep -oE 'gma3_[0-9]+(\.[0-9]+){2,3}' <<<"$rel" | head -n 1 | cut -c6-)"
  sf="$(_ma3_state)"
  mkdir -p "${sf%/*}"
  printf 'version=%s\nexe=%s\n' "$ver" "$rel" >"$sf"
  echo "grandMA3 ${ver:-} installed. Shows folder: ~/Shows (drive S:)."
}

# _ma3_sandbox <workdir> <command...>: run inside bubblewrap, in its own PID
# namespace (needed for the fresh /proc, and so /proc/<pid>/root of the
# user's other programs cannot be used to reach the home folder). Kept: the
# GPU (/dev), /tmp (X11 socket, wineserver), and from the user's runtime dir
# only the sound and display sockets (no session D-Bus or systemd user
# manager, which could start programs outside the sandbox). Hidden: all of
# /home except the prefix and ~/Shows.
_ma3_sandbox() {
  local wd="$1" shows rt s
  local -a keep=()
  shift
  if [[ "$(bass_conf_get MA3_SANDBOX | tail -n1)" == off ]]; then
    (cd "$wd" && "$@")
    return
  fi
  if ! command -v bwrap >/dev/null 2>&1; then
    echo "bass ma3: bubblewrap (bwrap) not found; starting without the sandbox" >&2
    (cd "$wd" && "$@")
    return
  fi
  shows="$(bass_path "$HOME/Shows")"
  rt="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  for s in "${WAYLAND_DISPLAY:-wayland-0}" pipewire-0 pulse/native; do
    [[ -e "$(bass_path "$rt/$s")" ]] && keep+=(--bind "$rt/$s" "$rt/$s")
  done
  if [[ -n "${XAUTHORITY:-}" && -e "$(bass_path "$XAUTHORITY")" ]]; then
    keep+=(--ro-bind "$XAUTHORITY" "$XAUTHORITY")
  fi
  bwrap --die-with-parent --new-session --unshare-pid \
    --ro-bind / / \
    --dev-bind /dev /dev \
    --proc /proc \
    --bind /tmp /tmp \
    --tmpfs /run/user \
    --dir "$rt" \
    "${keep[@]}" \
    --tmpfs /home \
    --dir "$HOME" \
    --bind "$WINEPREFIX" "$WINEPREFIX" \
    --bind "$shows" "$shows" \
    --setenv HOME "$HOME" \
    --setenv WINEPREFIX "$WINEPREFIX" \
    --unsetenv DBUS_SESSION_BUS_ADDRESS \
    --chdir "$wd" \
    "$@"
}

# _ma3_lock: $XDG_RUNTIME_DIR/bass/ma3.lock, held by `bass ma3 launch` for as
# long as MA3 (and its wineserver) runs; bass_ma3_running sees it.
_ma3_lock() { bass_path "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bass/ma3.lock"; }

_ma3_launch() {
  local rel dos turned_on=0 rc=0 lockfd="" lock
  if ! _ma3_installed; then
    bass_die 3 "grandMA3 is not installed. Install it with: bass ma3 install <installer.exe>"
  fi
  command -v wine >/dev/null 2>&1 || bass_die 3 "wine is not installed (package wine-staging)"
  _ma3_env
  # Let Wine finish any prefix update first: it recreates z: and the shell
  # folder links. Then undo that, then start MA3.
  wine wineboot -u >/dev/null 2>&1
  command -v wineserver >/dev/null 2>&1 && wineserver -w >/dev/null 2>&1
  _ma3_drives || bass_die 1 "could not set up the S: drive"
  rel="$(_ma3_state_get exe)"
  dos="C:\\${rel//\//\\}"

  # Show Mode for the session, unless the owner already had it on.
  # shellcheck disable=SC1091
  . "${BASS_LIB:-/usr/lib/bass}/show.sh"
  if ! bass_show_is_on; then
    if (bass_show_main on >/dev/null); then
      turned_on=1
    else
      echo "bass ma3: could not turn Show Mode on; starting anyway" >&2
    fi
  fi
  _ma3_launch_done() {
    if ((turned_on)); then
      turned_on=0
      (bass_show_main off >/dev/null) || echo "bass ma3: could not turn Show Mode off" >&2
    fi
  }
  trap '_ma3_launch_done' EXIT
  trap '_ma3_launch_done; exit 130' INT TERM HUP
  # "grandMA3 is running" for bass voice shutdown, whatever the processes are
  # called. Shared lock: a second launch holds it too. MA3 itself does not get
  # the descriptor (it ends with this shell).
  lock="$(_ma3_lock)"
  if mkdir -p "${lock%/*}" && exec {lockfd}>"$lock"; then
    flock -s "$lockfd" 2>/dev/null || true
  fi
  _ma3_sandbox "$(dirname "$WINEPREFIX/drive_c/$rel")" wine "$dos" {lockfd}>&- || rc=$?
  command -v wineserver >/dev/null 2>&1 && wineserver -w {lockfd}>&-
  [[ -n "$lockfd" ]] && exec {lockfd}>&-
  _ma3_launch_done
  _ma3_drives || true
  trap - INT TERM HUP EXIT
  return "$rc"
}

_ma3_status() {
  local json="$1" ver="" inst=false p
  p="$(_ma3_prefix)"
  if _ma3_installed; then
    inst=true
    ver="$(_ma3_state_get version)"
  fi
  if ((json)); then
    if [[ -n "$ver" ]]; then
      bass_json installed "$inst" version:str "$ver" prefix "$p"
    else
      bass_json installed "$inst" version null prefix "$p"
    fi
  elif [[ "$inst" == true ]]; then
    echo "grandMA3: installed${ver:+ (version $ver)}"
    echo "Prefix: $p"
  else
    echo "grandMA3: not installed"
    echo "Prefix: $p"
  fi
}

bass_ma3_main() {
  local action="" json=0 a rest=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) if [[ -z "$action" ]]; then action="$a"; else rest+=("$a"); fi ;;
    esac
  done
  case "$action" in
    install) _ma3_install "${rest[@]}" ;;
    launch) _ma3_launch ;;
    status) _ma3_status "$json" ;;
    *)
      echo "Usage: bass ma3 install <installer.exe> | launch | status [--json]" >&2
      return 2
      ;;
  esac
}
