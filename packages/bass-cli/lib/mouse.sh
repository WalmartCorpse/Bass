#!/usr/bin/env bash
# bass mouse - mouse tuning (1.4 item 16): a fixed rotation through a libinput
# quirk, three acceleration presets, and Piper (DPI, polling rate) on demand.
# shellcheck shell=bash
#
# Ban safety (owner rules): every transform is fixed and global, set once and
# applied by the compositor to all motion. Nothing here reads game state or the
# screen, changes anything per game, injects input or adds a device, and
# nothing new runs in the background (no evdev filter, no kernel module, and
# ratbagd only while Piper is open).
#
# The mouse is found through KWin's input devices (pointer, not a touchpad, not
# an alphanumeric keyboard, not virtual), never by a hardcoded model. A mouse
# can show up as two devices (the G703 LIGHTSPEED: 046d:4086 through its
# receiver, 046d:c090 on the cable). When libratbag's data file for the mouse
# lists both ids, they count as one mouse: prepare writes the quirk for every
# id in that file, and settings go to every one of its devices KWin has now.
#
#  list [--json]       {"mice":[{"sysname","name","vid","pid","rotation_supported"}]}
#  status [--json]     {"device":sysname|null,"name","choose","quirk",
#                       "relogin_needed","rotation_supported","rotation",
#                       "rotation_works":true|false|null,
#                       "accel":"flat|gentle|classic|custom"|null,"piper"}
#                      quirk: Bass's quirk covers this mouse.
#                      relogin_needed: prepare ran in this login session (same
#                        boot and XDG_SESSION_ID), so libinput has not read the
#                        quirk yet: "log out first". quirk true, rotation not
#                        supported and relogin_needed false: rotation stopped
#                        working (a libinput or KWin update).
#                      rotation_works: false when a test-apply in this login
#                        session was not read back (KWin or libinput ignored
#                        it; a new session tries again: null), true when it
#                        was read back, null when not tried.
#  prepare             bass-root mouse-quirk <vid> <pid>...; then log out once
#  test-begin          flat acceleration live, for the swipe test (the owner's
#                      values are saved first: KWin writes kcminputrc itself)
#  test-end            the saved values back, live and in kcminputrc; the
#                      saved file stays (exit 1) until both worked
#  test-apply <deg>    rotation 0-359 to kcminputrc and live, then read back;
#                      not read back: exit 3 and rotation_works false
#  undo                the rotation before the last test-apply/undo
#  accel flat|gentle|classic
#  piper               bass-root ratbag-start, Piper, bass-root ratbag-stop
#  Every action takes --device <sysname> (needed with two different mice).
# Exit codes: 0 ok, 1 error, 2 usage, 3 not available.

# --- KWin names, checked against KWin git master 421af302 (2026-12-18,
# Plasma 6.8 development; D14 confirms them on the packaged KWin) ---
# src/backends/libinput/connection.cpp registers the manager object at
# /org/kde/KWin/InputDevice (org.kde.KWin.InputDeviceManager, property
# devicesSysNames); device.cpp registers each device at
# /org/kde/KWin/InputDevice/<sysName> (org.kde.KWin.InputDevice) with
# ExportAllProperties; the property names are device.h's Q_PROPERTYs.
_MOUSE_BUS=org.kde.KWin
_MOUSE_PATH=/org/kde/KWin/InputDevice
_MOUSE_MGR_IFACE=org.kde.KWin.InputDeviceManager
_MOUSE_DEV_IFACE=org.kde.KWin.InputDevice
_MOUSE_P_LIST=devicesSysNames
_MOUSE_P_NAME=name
_MOUSE_P_VENDOR=vendor
_MOUSE_P_PRODUCT=product
_MOUSE_P_POINTER=pointer
_MOUSE_P_TOUCHPAD=touchpad
_MOUSE_P_KEYBOARD=alphaNumericKeyboard # "keyboard" is true for a gaming mouse's macro keys too
_MOUSE_P_VIRTUAL=isVirtual
_MOUSE_P_ROT_OK=supportsRotation # libinput_device_config_rotation_is_available
_MOUSE_P_ROT=rotation            # quint32 (busctl "u"), degrees clockwise
_MOUSE_P_FLAT=pointerAccelerationProfileFlat
_MOUSE_P_ADAPTIVE=pointerAccelerationProfileAdaptive
_MOUSE_P_ACCEL=pointerAcceleration # qreal (busctl "d")
# kcminputrc: Connection::applyDeviceConfig (connection.cpp) uses
# group("Libinput").group(QString::number(vendor)).group(QString::number(
# product)).group(name): decimal ids, KWin's device name. Keys (device.cpp
# s_configData): Rotation (uint), PointerAccelerationProfile (the libinput
# enum as an int: 1 flat, 2 adaptive), PointerAcceleration (a string, KWin
# writes 3 decimals). KWin's live setters write these keys themselves.
# Reading parses the file directly (kreadconfig6 cannot be told apart per key
# in tests); KConfig escapes "[" "]" in group names, which mouse names do not
# use (D14: compare with kreadconfig6 on the PC).
_MOUSE_KCM=kcminputrc
_MOUSE_KCM_GROUP=Libinput
_MOUSE_K_ROT=Rotation
_MOUSE_K_PROFILE=PointerAccelerationProfile
_MOUSE_K_ACCEL=PointerAcceleration
_MOUSE_QUIRKS=/etc/libinput/local-overrides.quirks
_MOUSE_RATBAG=/usr/share/libratbag

# _mouse_state_dir: ~/.local/state/bass (XDG_STATE_HOME honoured).
_mouse_state_dir() {
  bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass"
}

# _mouse_busctl <verb> <args>...: KWin over the session bus, bounded, without
# Steam's preload. "--" first so a negative number is never read as an option.
_mouse_busctl() {
  command -v busctl >/dev/null 2>&1 || return 1
  env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 5 busctl --user -- "$@" </dev/null 2>/dev/null
}

# _mouse_get <sysname|""> <prop>: the property's value (type letter dropped;
# strings unquoted). The manager object when sysname is empty.
_mouse_get() {
  local path="$_MOUSE_PATH" iface="$_MOUSE_MGR_IFACE" line v
  if [[ -n "$1" ]]; then
    path+="/$1"
    iface="$_MOUSE_DEV_IFACE"
  fi
  line="$(_mouse_busctl get-property "$_MOUSE_BUS" "$path" "$iface" "$2" | head -n 1)" || return 1
  case "$line" in
    's "'*)
      v="${line#s \"}"
      v="${v%\"}"
      v="${v//\\\"/\"}"
      printf '%s\n' "${v//\\\\/\\}"
      ;;
    as\ *) grep -oE '"[^"]*"' <<<"$line" | tr -d '"' ;;
    [a-z]\ *) printf '%s\n' "${line#* }" ;;
    *) return 1 ;;
  esac
}

# _mouse_set <sysname> <prop> <type> <value>: set a device property live.
_mouse_set() {
  _mouse_busctl set-property "$_MOUSE_BUS" "$_MOUSE_PATH/$1" "$_MOUSE_DEV_IFACE" "$2" "$3" "$4" >/dev/null
}

# Mice found by _mouse_scan, one index each. _M_KWIN=1 when KWin answered.
_M_SYS=() _M_NAME=() _M_VDEC=() _M_PDEC=() _M_VID=() _M_PID=() _M_ROTOK=() _M_RB=()
_M_KWIN=0

# _mouse_scan: fill the _M_* arrays from KWin. No KWin: no mice.
_mouse_scan() {
  local s name v p list
  _M_SYS=() _M_NAME=() _M_VDEC=() _M_PDEC=() _M_VID=() _M_PID=() _M_ROTOK=() _M_RB=()
  _M_KWIN=0
  list="$(_mouse_get "" "$_MOUSE_P_LIST")" && _M_KWIN=1
  while IFS= read -r s; do
    [[ "$s" =~ ^event[0-9]+$ ]] || continue
    [[ "$(_mouse_get "$s" "$_MOUSE_P_POINTER")" == true ]] || continue
    [[ "$(_mouse_get "$s" "$_MOUSE_P_TOUCHPAD")" == true ]] && continue
    [[ "$(_mouse_get "$s" "$_MOUSE_P_KEYBOARD")" == true ]] && continue
    [[ "$(_mouse_get "$s" "$_MOUSE_P_VIRTUAL")" == true ]] && continue
    v="$(_mouse_get "$s" "$_MOUSE_P_VENDOR")"
    p="$(_mouse_get "$s" "$_MOUSE_P_PRODUCT")"
    [[ "$v" =~ ^[0-9]{1,5}$ && "$p" =~ ^[0-9]{1,5}$ ]] || continue
    ((10#$v <= 65535 && 10#$p <= 65535)) || continue
    name="$(_mouse_get "$s" "$_MOUSE_P_NAME")"
    _M_SYS+=("$s")
    _M_NAME+=("$name")
    _M_VDEC+=("$((10#$v))")
    _M_PDEC+=("$((10#$p))")
    _M_VID+=("$(printf '%04x' "$((10#$v))")")
    _M_PID+=("$(printf '%04x' "$((10#$p))")")
    if [[ "$(_mouse_get "$s" "$_MOUSE_P_ROT_OK")" == true ]]; then _M_ROTOK+=(true); else _M_ROTOK+=(false); fi
    _M_RB+=("$(_mouse_ratbag_file "${_M_VID[-1]}" "${_M_PID[-1]}")")
  done <<<"$list"
}

# _mouse_ratbag_ids <file>: "vid pid" for every usb id in a libratbag
# .device file's DeviceMatch= (file read only, no daemon).
_mouse_ratbag_ids() {
  local line m
  line="$(grep -m 1 '^DeviceMatch=' "$1" 2>/dev/null)" || return 0
  line="${line#DeviceMatch=}"
  for m in ${line//;/ }; do
    m="${m,,}"
    [[ "$m" =~ ^usb:([0-9a-f]{4}):([0-9a-f]{4})$ ]] && echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
  done
  return 0
}

# _mouse_ratbag_file <vid> <pid>: libratbag's data file for the mouse, if any
# (shows the Piper button and joins the mouse's receiver and cable ids).
_mouse_ratbag_file() {
  local f v p
  for f in "$(bass_path "$_MOUSE_RATBAG")"/*.device; do
    [[ -f "$f" ]] || continue
    while read -r v p; do
      [[ "$v" == "$1" && "$p" == "$2" ]] && { echo "$f"; return 0; }
    done < <(_mouse_ratbag_ids "$f")
  done
  return 0
}

# _mouse_pick [sysname]: set _M_IDX (-1: none) and _M_CHOOSE (1: several
# different mice and none named). Returns 3 if the named device is not a mouse.
_mouse_pick() {
  local i
  _M_IDX=-1 _M_CHOOSE=0
  _mouse_scan
  if [[ -n "$1" ]]; then
    for i in "${!_M_SYS[@]}"; do
      [[ "${_M_SYS[i]}" == "$1" ]] && { _M_IDX=$i; return 0; }
    done
    echo "bass: no mouse $1 (bass mouse list)" >&2
    return 3
  fi
  ((${#_M_SYS[@]})) || return 0
  _M_IDX=0
  for i in "${!_M_SYS[@]}"; do
    # one mouse on receiver and cable: libratbag's file joins them
    if [[ -z "${_M_RB[0]}" || "${_M_RB[i]}" != "${_M_RB[0]}" ]] && ((i > 0)); then
      _M_IDX=-1 _M_CHOOSE=1
      return 0
    fi
  done
  return 0
}

# _mouse_targets: the picked mouse's indices: itself, then its other devices
# (same libratbag file) that KWin has now.
_mouse_targets() {
  local i
  echo "$_M_IDX"
  [[ -n "${_M_RB[_M_IDX]}" ]] || return 0
  for i in "${!_M_SYS[@]}"; do
    ((i != _M_IDX)) && [[ "${_M_RB[i]}" == "${_M_RB[_M_IDX]}" ]] && echo "$i"
  done
  return 0
}

# _mouse_need [sysname]: pick, or explain and return 2/3.
_mouse_need() {
  _mouse_pick "$1" || return 3
  if ((_M_CHOOSE)); then
    echo "bass: more than one mouse; pick one with --device <sysname> (bass mouse list)" >&2
    return 2
  fi
  if ((_M_IDX < 0)); then
    echo "bass: no mouse found" >&2
    return 3
  fi
}

# --- kcminputrc ---
_mouse_kcm_file() {
  bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/$_MOUSE_KCM"
}

# _mouse_kcm_get <idx> <key>: the key's value in the device's group (empty if unset).
_mouse_kcm_get() {
  _mouse_kcm_get_g "${_M_VDEC[$1]}" "${_M_PDEC[$1]}" "${_M_NAME[$1]}" "$2"
}

# _mouse_kcm_get_g <vendor dec> <product dec> <name> <key>: the same by group.
# The values go to awk through ENVIRON (-v would turn "\" in a name into an
# escape).
_mouse_kcm_get_g() {
  local f
  f="$(_mouse_kcm_file)"
  [[ -f "$f" ]] || return 0
  MOUSE_H="[$_MOUSE_KCM_GROUP][$1][$2][$3]" MOUSE_K="$4" awk '
    BEGIN { h = ENVIRON["MOUSE_H"]; k = ENVIRON["MOUSE_K"] }
    /^\[/ { in_g = ($0 == h); next }
    in_g && index($0, k "=") == 1 { v = substr($0, length(k) + 2) }
    END { if (v != "") print v }' "$f"
}

# _mouse_kcm_set <idx> <key> <value|"">: write (empty: delete) the key.
_mouse_kcm_set() {
  _mouse_kcm_set_g "${_M_VDEC[$1]}" "${_M_PDEC[$1]}" "${_M_NAME[$1]}" "$2" "$3"
}

# _mouse_kcm_set_g <vendor dec> <product dec> <name> <key> <value|"">: the
# same by group, so a mouse that is not plugged in can be written too.
_mouse_kcm_set_g() {
  local g=(--file "$_MOUSE_KCM" --group "$_MOUSE_KCM_GROUP" --group "$1"
    --group "$2" --group "$3" --key "$4")
  local v="$5"
  command -v kwriteconfig6 >/dev/null 2>&1 || return 1
  if [[ -n "$v" ]]; then
    kwriteconfig6 "${g[@]}" -- "$v" </dev/null >/dev/null 2>&1
  else
    kwriteconfig6 "${g[@]}" --delete </dev/null >/dev/null 2>&1
  fi
}

# --- state files (all in ~/.local/state/bass) ---
# _mouse_mark <file> <id> add|del|has: a set of "vid:pid" lines.
_mouse_mark() {
  local f
  f="$(_mouse_state_dir)/$1"
  case "$3" in
    has) [[ -f "$f" ]] && grep -qxF -- "$2" "$f" ;;
    add)
      _mouse_mark "$1" "$2" has && return 0
      mkdir -p "${f%/*}" && echo "$2" >>"$f"
      ;;
    del)
      [[ -f "$f" ]] || return 0
      { grep -vxF -- "$2" "$f" || true; } >"$f.tmp" && mv -f "$f.tmp" "$f"
      ;;
  esac
}

# _mouse_session: this boot and login session as one word (F16: "log out
# first"; the rotation-ignored mark). XDG_SESSION_ID (pam_systemd), else the
# kernel's /proc/self/sessionid (4294967295 = none).
_mouse_session() {
  local b s="${XDG_SESSION_ID:-}"
  b="$(cat "$(bass_path /proc/sys/kernel/random/boot_id)" 2>/dev/null)"
  if [[ -z "$s" ]]; then
    s="$(cat "$(bass_path /proc/self/sessionid)" 2>/dev/null)"
    [[ "$s" == 4294967295 ]] && s=""
  fi
  b="${b//[^0-9a-f-]/}" s="${s//[^0-9A-Za-z_-]/}"
  printf '%s/%s\n' "$b" "$s"
}

# _mouse_ignored <id> has|add|del: "this session ignored the rotation",
# kept with the session key: a new login (or boot) tries again.
_mouse_ignored() {
  local f
  f="$(_mouse_state_dir)/mouse-rotation-ignored"
  case "$2" in
    has) [[ -f "$f" ]] && grep -qxF -- "$1 $(_mouse_session)" "$f" ;;
    add)
      _mouse_ignored "$1" del
      mkdir -p "${f%/*}" && echo "$1 $(_mouse_session)" >>"$f"
      ;;
    del)
      [[ -f "$f" ]] || return 0
      { grep -v -- "^$1 " "$f" || true; } >"$f.tmp" && mv -f "$f.tmp" "$f"
      ;;
  esac
}

# _mouse_quirk_has <vid> <pid>: Bass's quirk section has a stanza for the id.
_mouse_quirk_has() {
  local f
  f="$(bass_path "$_MOUSE_QUIRKS")"
  [[ -f "$f" ]] || return 1
  MOUSE_V="MatchVendor=0x${1^^}" MOUSE_P="MatchProduct=0x${2^^}" awk '
    BEGIN { v = ENVIRON["MOUSE_V"]; p = ENVIRON["MOUSE_P"] }
    $0 == "# BEGIN bass-mouse" { in_s = 1; next }
    $0 == "# END bass-mouse" { in_s = 0; next }
    !in_s { next }
    /^\[/ { ven = 0; next }
    $0 == v { ven = 1; next }
    $0 == p && ven { found = 1 }
    END { exit !found }' "$f"
}

# _mouse_rotation <idx>: the current angle (live, else kcminputrc, else 0).
_mouse_rotation() {
  local r
  r="$(_mouse_get "${_M_SYS[$1]}" "$_MOUSE_P_ROT")"
  [[ "$r" =~ ^[0-9]+$ ]] || r="$(_mouse_kcm_get "$1" "$_MOUSE_K_ROT")"
  [[ "$r" =~ ^[0-9]+$ ]] || r=0
  echo "$((10#$r % 360))"
}

# _mouse_accel_name <profile> <speed>: flat|gentle|classic|custom.
_mouse_accel_name() {
  local s
  s="$(LC_ALL=C awk -v a="${2:-0}" 'BEGIN { printf "%.2f", a + 0 }')"
  case "$1 $s" in
    "1 0.00" | "1 -0.00") echo flat ;;
    "2 -0.50") echo gentle ;;
    "2 0.00" | "2 -0.00") echo classic ;;
    *) echo custom ;;
  esac
}

# _mouse_test_file: the swipe test's saved values (KEY=value lines).
_mouse_test_file() { echo "$(_mouse_state_dir)/mouse-test"; }

# _mouse_test_get <key>: one saved value, only when it is well formed.
_mouse_test_get() {
  local f k v
  f="$(_mouse_test_file)"
  [[ -f "$f" ]] || return 0
  while IFS='=' read -r k v; do
    [[ "$k" == "$1" ]] || continue
    [[ "$k" == NAME ]] && { printf '%s\n' "$v"; continue; }
    [[ "$v" =~ ^(event[0-9]+|[0-9a-f]{4}:[0-9a-f]{4}|-?[0-9]+(\.[0-9]+)?|true|false)$ ]] && echo "$v"
  done <"$f"
  return 0
}

# _mouse_accel <idx>: the preset in use (during a swipe test: the saved one).
_mouse_accel() {
  local p a i="$1"
  if [[ "$(_mouse_test_get ID)" == "${_M_VID[i]}:${_M_PID[i]}" ]]; then
    p="$(_mouse_test_get KCM_PROFILE)" a="$(_mouse_test_get KCM_ACCEL)"
    [[ -n "$p" ]] || { [[ "$(_mouse_test_get LIVE_FLAT)" == true ]] && p=1 || p=2; }
    [[ -n "$a" ]] || a="$(_mouse_test_get LIVE_ACCEL)"
  else
    p="$(_mouse_kcm_get "$i" "$_MOUSE_K_PROFILE")"
    a="$(_mouse_kcm_get "$i" "$_MOUSE_K_ACCEL")"
    if [[ -z "$p" ]]; then
      [[ "$(_mouse_get "${_M_SYS[i]}" "$_MOUSE_P_FLAT")" == true ]] && p=1 || p=2
    fi
    [[ -n "$a" ]] || a="$(_mouse_get "${_M_SYS[i]}" "$_MOUSE_P_ACCEL")"
  fi
  [[ "$a" =~ ^-?[0-9]+(\.[0-9]+)?$ ]] || a=0
  _mouse_accel_name "$p" "$a"
}

# --- list / status ---
_mouse_list() {
  local json="$1" i out="" sep=""
  _mouse_scan
  if ((json)); then
    for i in "${!_M_SYS[@]}"; do
      out+="$sep{\"sysname\":$(_bass_json_str "${_M_SYS[i]}"),\"name\":$(_bass_json_str "${_M_NAME[i]}")"
      out+=",\"vid\":\"${_M_VID[i]}\",\"pid\":\"${_M_PID[i]}\",\"rotation_supported\":${_M_ROTOK[i]}}"
      sep=","
    done
    printf '{"mice":[%s]}\n' "$out"
    return 0
  fi
  ((${#_M_SYS[@]})) || { echo "No mouse found."; return 0; }
  for i in "${!_M_SYS[@]}"; do
    printf '%s  %s (%s:%s)\n' "${_M_SYS[i]}" "${_M_NAME[i]}" "${_M_VID[i]}" "${_M_PID[i]}"
  done
}

_mouse_status() {
  local json="$1" dev="$2" i id quirk=false relog=false rot=0 works=null accel=null piper=false sup=false prep
  _mouse_pick "$dev" || return 3
  i="$_M_IDX"
  if ((i >= 0)); then
    id="${_M_VID[i]}:${_M_PID[i]}"
    sup="${_M_ROTOK[i]}"
    _mouse_quirk_has "${_M_VID[i]}" "${_M_PID[i]}" && quirk=true
    prep="$(cat "$(_mouse_state_dir)/mouse-prepared" 2>/dev/null)"
    [[ "$quirk" == true && "$sup" == false && -n "$prep" && "$prep" == "$(_mouse_session)" ]] && relog=true
    rot="$(_mouse_rotation "$i")"
    if _mouse_ignored "$id" has; then
      works=false
    elif [[ "$sup" == true ]] && _mouse_mark mouse-rotation-ok "$id" has; then
      works=true
    fi
    accel="$(_mouse_accel "$i")"
    [[ -n "${_M_RB[i]}" ]] && piper=true
  fi
  if ((json)); then
    bass_json device "$( ((i >= 0)) && echo "${_M_SYS[i]}" || echo null)" \
      name:str "$( ((i >= 0)) && echo "${_M_NAME[i]}")" \
      choose "$( ((_M_CHOOSE)) && echo true || echo false)" quirk "$quirk" relogin_needed "$relog" \
      rotation_supported "$sup" rotation "$rot" rotation_works "$works" accel "$accel" piper "$piper"
    return 0
  fi
  if ((_M_CHOOSE)); then
    echo "More than one mouse: pick one with --device <sysname>."
    _mouse_list 0
    return 0
  fi
  ((i >= 0)) || { echo "No mouse found."; return 0; }
  echo "Mouse: ${_M_NAME[i]}"
  if [[ "$works" == false ]]; then
    echo "Rotation: this session ignores it (libinput or KWin); nothing was changed"
  elif [[ "$sup" == true ]]; then
    echo "Rotation: ${rot}°"
  elif [[ "$relog" == true ]]; then
    echo "Rotation: ready after you log out and log back in once"
  elif [[ "$quirk" == true ]]; then
    echo "Rotation stopped working after an update"
  else
    echo "Rotation: not set up yet (bass mouse prepare)"
  fi
  case "$accel" in
    flat) echo "Speed curve: Flat" ;;
    gentle) echo "Speed curve: Gentle" ;;
    classic) echo "Speed curve: Classic" ;;
    *) echo "Speed curve: your own setting" ;;
  esac
  [[ "$piper" == true ]] && echo "DPI and polling rate: bass mouse piper"
  return 0
}

# --- prepare ---
_mouse_prepare() {
  local i v p pairs=() seen=" " all=1 d
  _mouse_need "$1" || return
  i="$_M_IDX"
  while read -r v p; do
    [[ "$seen" == *" $v:$p "* ]] && continue
    ((${#pairs[@]} < 8)) || break
    seen+="$v:$p "
    pairs+=("$v" "$p")
    _mouse_quirk_has "$v" "$p" || all=0
  done < <(echo "${_M_VID[i]} ${_M_PID[i]}"; [[ -n "${_M_RB[i]}" ]] && _mouse_ratbag_ids "${_M_RB[i]}")
  if ((all)) && [[ "${_M_ROTOK[i]}" == true ]]; then
    echo "Rotation is already available for ${_M_NAME[i]}."
    return 0
  fi
  bass_root mouse-quirk "${pairs[@]}" || { echo "bass: could not write the mouse quirk" >&2; return 1; }
  d="$(_mouse_state_dir)"
  mkdir -p "$d" && _mouse_session >"$d/mouse-prepared"
  echo "Done. Rotation for ${_M_NAME[i]} is ready after you log out and log back in once."
}

# --- rotation ---
# _mouse_rotate_to <deg>: set the picked mouse's rotation (all its devices
# that offer it), read it back. Returns 3 when it was not read back.
_mouse_rotate_to() {
  local deg="$1" i id prev f t got old ok=1
  i="$_M_IDX"
  id="${_M_VID[i]}:${_M_PID[i]}"
  if [[ "${_M_ROTOK[i]}" != true ]]; then
    echo "Rotation is not available for ${_M_NAME[i]} right now (bass mouse status)." >&2
    return 3
  fi
  # the owner's saved angle (KWin keeps kcminputrc equal to the live one)
  prev="$(_mouse_kcm_get "$i" "$_MOUSE_K_ROT")"
  if [[ "$prev" =~ ^[0-9]{1,3}$ ]] && ((10#$prev < 360)); then
    prev=$((10#$prev))
  else
    prev="$(_mouse_rotation "$i")"
  fi
  f="$(_mouse_state_dir)/mouse-prev"
  mkdir -p "${f%/*}"
  { [[ -f "$f" ]] && grep -v "^$id " "$f"; echo "$id $prev"; } >"$f.tmp" && mv -f "$f.tmp" "$f"
  while read -r t; do
    [[ "${_M_ROTOK[t]}" == true ]] || continue
    old="$(_mouse_kcm_get "$t" "$_MOUSE_K_ROT")"
    _mouse_kcm_set "$t" "$_MOUSE_K_ROT" "$deg"
    _mouse_set "${_M_SYS[t]}" "$_MOUSE_P_ROT" u "$deg"
    got="$(_mouse_get "${_M_SYS[t]}" "$_MOUSE_P_ROT")"
    if [[ "$got" != "$deg" ]]; then
      # not taken: kcminputrc goes back to what it said, so a later login
      # does not apply an angle the owner never saw work
      ok=0
      _mouse_kcm_set "$t" "$_MOUSE_K_ROT" "$old"
    fi
  done < <(_mouse_targets)
  if ((!ok)); then
    _mouse_mark mouse-rotation-ok "$id" del
    _mouse_ignored "$id" add
    echo "This session ignored the rotation (libinput or KWin); nothing else was changed." >&2
    return 3
  fi
  _mouse_ignored "$id" del
  _mouse_mark mouse-rotation-ok "$id" add
  echo "Rotation set to ${deg}°."
}

_mouse_test_apply() {
  local deg="$1"
  if [[ ! "$deg" =~ ^(0|[1-9][0-9]{0,2})$ ]] || ((deg > 359)); then
    echo "Usage: bass mouse test-apply <0-359> [--device <sysname>]" >&2
    return 2
  fi
  _mouse_need "$2" || return
  _mouse_rotate_to "$deg"
}

_mouse_undo() {
  local f id line
  _mouse_need "$1" || return
  id="${_M_VID[_M_IDX]}:${_M_PID[_M_IDX]}"
  f="$(_mouse_state_dir)/mouse-prev"
  line="$(grep -m 1 "^$id " "$f" 2>/dev/null)"
  line="${line#"$id "}"
  if [[ ! "$line" =~ ^[0-9]{1,3}$ ]] || ((line > 359)); then
    echo "Nothing to undo." >&2
    return 3
  fi
  _mouse_rotate_to "$((10#$line))"
}

# --- acceleration ---
# _mouse_live_accel <sysname> <profile 1|2> <speed>
_mouse_live_accel() {
  local rc=0
  if [[ "$2" == 1 ]]; then
    _mouse_set "$1" "$_MOUSE_P_FLAT" b true || rc=1
  else
    _mouse_set "$1" "$_MOUSE_P_ADAPTIVE" b true || rc=1
  fi
  _mouse_set "$1" "$_MOUSE_P_ACCEL" d "$3" || rc=1
  return "$rc"
}

_mouse_accel_set() {
  local p a t f testing=0
  case "$1" in
    flat) p=1 a=0 ;;
    gentle) p=2 a=-0.5 ;;
    classic) p=2 a=0 ;;
    *)
      echo "Usage: bass mouse accel flat|gentle|classic [--device <sysname>]" >&2
      return 2
      ;;
  esac
  _mouse_need "$2" || return
  f="$(_mouse_test_file)"
  [[ "$(_mouse_test_get ID)" == "${_M_VID[_M_IDX]}:${_M_PID[_M_IDX]}" ]] && testing=1
  while read -r t; do
    _mouse_kcm_set "$t" "$_MOUSE_K_PROFILE" "$p"
    _mouse_kcm_set "$t" "$_MOUSE_K_ACCEL" "$a"
    # during the swipe test the mouse stays flat; test-end puts this preset on
    if ((testing)) && ((t == _M_IDX)); then
      sed -i -e "s/^KCM_PROFILE=.*/KCM_PROFILE=$p/" -e "s/^KCM_ACCEL=.*/KCM_ACCEL=$a/" "$f"
      continue
    fi
    _mouse_live_accel "${_M_SYS[t]}" "$p" "$a"
  done < <(_mouse_targets)
  echo "Speed curve: $1."
}

# --- swipe test ---
_mouse_test_begin() {
  local i f lf la saved
  _mouse_need "$1" || return
  i="$_M_IDX"
  f="$(_mouse_test_file)"
  if [[ -f "$f" ]]; then
    saved="$(_mouse_test_get ID)"
    if [[ "$saved" != "${_M_VID[i]}:${_M_PID[i]}" ]]; then
      echo "bass: a swipe test for another mouse is still open; run bass mouse test-end first" >&2
      return 1
    fi
  else
    lf="$(_mouse_get "${_M_SYS[i]}" "$_MOUSE_P_FLAT")"
    la="$(_mouse_get "${_M_SYS[i]}" "$_MOUSE_P_ACCEL")"
    mkdir -p "${f%/*}"
    printf 'SYS=%s\nID=%s:%s\nVDEC=%s\nPDEC=%s\nKCM_PROFILE=%s\nKCM_ACCEL=%s\nLIVE_FLAT=%s\nLIVE_ACCEL=%s\nNAME=%s\n' \
      "${_M_SYS[i]}" "${_M_VID[i]}" "${_M_PID[i]}" "${_M_VDEC[i]}" "${_M_PDEC[i]}" \
      "$(_mouse_kcm_get "$i" "$_MOUSE_K_PROFILE")" "$(_mouse_kcm_get "$i" "$_MOUSE_K_ACCEL")" \
      "$lf" "$la" "${_M_NAME[i]//$'\n'/ }" >"$f"
  fi
  _mouse_live_accel "${_M_SYS[i]}" 1 0
}

# test-end: the owner's values back. The mouse is matched by its USB id (its
# eventN can change after a reconnect or reboot). KWin first (its setters
# write kcminputrc too), then kcminputrc from the saved values, which works
# even with the mouse unplugged. The saved file goes only once both are done:
# KWin wrote the test's flat values into kcminputrc, so it is the only copy.
_mouse_test_end() {
  local f id p a kp ka vd pd name i live=1 kcm=1
  f="$(_mouse_test_file)"
  [[ -f "$f" ]] || return 0
  id="$(_mouse_test_get ID)" vd="$(_mouse_test_get VDEC)" pd="$(_mouse_test_get PDEC)"
  name="$(_mouse_test_get NAME)"
  kp="$(_mouse_test_get KCM_PROFILE)" ka="$(_mouse_test_get KCM_ACCEL)"
  p="$kp" a="$ka"
  [[ -n "$p" ]] || { [[ "$(_mouse_test_get LIVE_FLAT)" == true ]] && p=1 || p=2; }
  [[ -n "$a" ]] || a="$(_mouse_test_get LIVE_ACCEL)"
  [[ -n "$a" ]] || a=0
  _mouse_scan
  ((_M_KWIN)) || live=0
  for i in "${!_M_SYS[@]}"; do
    [[ "${_M_VID[i]}:${_M_PID[i]}" == "$id" ]] || continue
    _mouse_live_accel "${_M_SYS[i]}" "$p" "$a" || live=0
  done
  if [[ -n "$id" && -n "$vd" && -n "$pd" && -n "$name" ]]; then
    _mouse_kcm_set_g "$vd" "$pd" "$name" "$_MOUSE_K_PROFILE" "$kp" || kcm=0
    _mouse_kcm_set_g "$vd" "$pd" "$name" "$_MOUSE_K_ACCEL" "$ka" || kcm=0
  else
    kcm=0
  fi
  if ((live && kcm)); then
    rm -f "$f"
    return 0
  fi
  if ((!kcm)); then
    echo "bass: your speed curve could not be put back; it is kept in $f. Run bass mouse test-end again." >&2
  else
    echo "bass: KWin could not be reached. Your speed curve is saved again and comes back at the next log-in; run bass mouse test-end again to finish." >&2
  fi
  return 1
}

# --- Piper ---
_MOUSE_RATBAG_UP=0
_mouse_ratbag_stop() {
  ((_MOUSE_RATBAG_UP)) || return 0
  _MOUSE_RATBAG_UP=0
  bass_root ratbag-stop >/dev/null 2>&1 || echo "bass: could not stop ratbagd" >&2
}

_mouse_piper() {
  local rc=0
  if ! command -v piper >/dev/null 2>&1; then
    echo "bass: Piper is not installed" >&2
    return 3
  fi
  # ratbagd is D-Bus activated (Piper would start it anyway); it is stopped
  # afterwards on every path, even when the start or Piper fails
  _MOUSE_RATBAG_UP=1
  trap '_mouse_ratbag_stop' EXIT
  trap '_mouse_ratbag_stop; exit 130' INT
  trap '_mouse_ratbag_stop; exit 143' TERM HUP
  bass_root ratbag-start >/dev/null 2>&1 || echo "bass: could not start ratbagd; Piper starts it itself" >&2
  env -u LD_PRELOAD -u LD_LIBRARY_PATH piper </dev/null || rc=$?
  _mouse_ratbag_stop
  trap - EXIT INT TERM HUP
  return "$rc"
}

_mouse_usage() {
  echo "Usage: bass mouse list|status [--json] | prepare | test-begin | test-end | test-apply <deg> | undo | accel flat|gentle|classic | piper  [--device <sysname>]" >&2
  return 2
}

bass_mouse_main() {
  local action="" json=0 dev="" args=()
  while (($#)); do
    case "$1" in
      --json) json=1 ;;
      --device)
        (($# >= 2)) || { _mouse_usage; return 2; }
        dev="$2"
        shift
        ;;
      *)
        if [[ -z "$action" ]]; then action="$1"; else args+=("$1"); fi
        ;;
    esac
    shift
  done
  if [[ -n "$dev" && ! "$dev" =~ ^event[0-9]+$ ]]; then
    echo "bass: invalid device: $dev" >&2
    return 2
  fi
  local n="${#args[@]}"
  case "$action" in
    list) ((n == 0)) || { _mouse_usage; return; }; _mouse_list "$json" ;;
    status) ((n == 0)) || { _mouse_usage; return; }; _mouse_status "$json" "$dev" ;;
    prepare) ((n == 0)) || { _mouse_usage; return; }; _mouse_prepare "$dev" ;;
    test-begin) ((n == 0)) || { _mouse_usage; return; }; _mouse_test_begin "$dev" ;;
    test-end) ((n == 0)) || { _mouse_usage; return; }; _mouse_test_end ;;
    test-apply) ((n == 1)) || { _mouse_usage; return; }; _mouse_test_apply "${args[0]}" "$dev" ;;
    undo) ((n == 0)) || { _mouse_usage; return; }; _mouse_undo "$dev" ;;
    accel) ((n == 1)) || { _mouse_usage; return; }; _mouse_accel_set "${args[0]}" "$dev" ;;
    piper) ((n == 0)) || { _mouse_usage; return; }; _mouse_piper ;;
    *) _mouse_usage ;;
  esac
}
