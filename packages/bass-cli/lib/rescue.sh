#!/usr/bin/env bash
# bass rescue [list] | set-default <id> | chroot | report  [--device DEV] [--json]
# shellcheck shell=bash
#
# Repair an installed Bass system from the Bass USB stick (live mode only).
#  - Live detection: /run/archiso exists only on the archiso live system. On
#    an installed system every action exits 2 before anything is mounted.
#  - The user-side half only validates arguments; everything that mounts or
#    changes the disk runs in `bass-root rescue ...` (pkexec, polkit).
#  - Finding the volume: every Btrfs partition from lsblk is mounted at its
#    top level (subvolid=5), read-only, on /run/bass/rescue/top; the first one whose
#    @/usr/lib/os-release says ID=bass is used (or the one given by --device).
#  - Layout (CachyOS/Calamares, see iso/README.md): root subvolume @ with
#    snapper's snapshots nested at @/.snapshots/<n>/snapshot, ESP on /boot.
#  - set-default <id>: Limine boots with rootflags=subvol=/@, so only changing
#    the Btrfs default subvolume would do nothing. Instead a writable copy of
#    snapshot <id> becomes the new @ (the broken @ is kept as
#    @bass-broken-<time>), the snapshot history moves into the new @, the
#    Btrfs default is pointed at it, and limine-update runs inside the
#    restored system so the boot partition gets that system's kernel back.
#  - report: prints the newest saved boot report (/var/lib/bass/reports).

_rescue_usage() {
  echo "Usage: bass rescue [list [--json] | set-default <id> | chroot | report] [--device /dev/...]" >&2
}

_rescue_is_live() {
  [[ -d "$(bass_path /run/archiso)" ]]
}

# _rescue_parse <args...>: sets R_ACTION R_JSON R_DEVICE R_ID; returns 2 on bad usage.
_rescue_parse() {
  R_ACTION="" R_JSON=0 R_DEVICE="" R_ID="" R_HAVE_ID=0
  while (($#)); do
    case "$1" in
      --json) R_JSON=1 ;;
      --device)
        (($# >= 2)) || { echo "bass: --device needs a path" >&2; return 2; }
        R_DEVICE="$2"
        shift
        ;;
      *)
        if [[ -z "$R_ACTION" ]]; then
          R_ACTION="$1"
        elif ((!R_HAVE_ID)); then
          R_ID="$1"
          R_HAVE_ID=1
        else
          return 2
        fi
        ;;
    esac
    shift
  done
  [[ -n "$R_ACTION" ]] || R_ACTION=list
  case "$R_ACTION" in
    list | chroot | report) ((!R_HAVE_ID)) || return 2 ;;
    set-default)
      [[ "$R_ID" =~ ^[1-9][0-9]{0,8}$ ]] || { echo "bass: snapshot id must be a positive number" >&2; return 2; }
      ;;
    *) return 2 ;;
  esac
  if [[ -n "$R_DEVICE" ]]; then
    if [[ ! "$R_DEVICE" =~ ^/dev/[A-Za-z0-9._/-]+$ || "$R_DEVICE" == *..* ]]; then
      echo "bass: --device must be a /dev path" >&2
      return 2
    fi
  fi
  return 0
}

# --- root half (runs inside bass-root) --------------------------------------

_rescue_top() { bass_path /run/bass/rescue/top; }
_rescue_rootmnt() { bass_path /run/bass/rescue/root; }

R_TOP_MOUNTED=0
R_TOP_RW=0
R_ROOT_MOUNTED=0

# _rescue_top_rw: make the top-level mount writable. Needed before writing
# and before mounting @ read-write (btrfs refuses rw and ro mounts of the
# same filesystem side by side).
_rescue_top_rw() {
  ((R_TOP_RW)) && return 0
  mount -o remount,rw "$(_rescue_top)" || bass_die 1 "could not make $R_DEV writable"
  R_TOP_RW=1
}
_rescue_cleanup() {
  if ((R_ROOT_MOUNTED)); then
    umount -R "$(_rescue_rootmnt)" || echo "bass-root: could not unmount $(_rescue_rootmnt)" >&2
    R_ROOT_MOUNTED=0
  fi
  if ((R_TOP_MOUNTED)); then
    umount "$(_rescue_top)" || echo "bass-root: could not unmount $(_rescue_top)" >&2
    R_TOP_MOUNTED=0
  fi
}

_rescue_is_bass() {
  local top="$1" f
  for f in "$top/@/usr/lib/os-release" "$top/@/etc/os-release"; do
    if [[ -f "$f" && ! -L "$f" ]] && grep -qx 'ID=bass' "$f"; then
      return 0
    fi
  done
  return 1
}

# _rescue_open <device-or-empty>: mount the top level of the Bass volume on
# _rescue_top and set R_DEV, or exit 3 if there is none.
_rescue_open() {
  local want="$1" top dev
  local -a devs=()
  top="$(_rescue_top)"
  if [[ -n "$want" ]]; then
    devs=("$want")
  else
    while read -r dev fs; do
      [[ "$fs" == btrfs && "$dev" == /dev/* ]] && devs+=("$dev")
    done < <(lsblk -rnpo PATH,FSTYPE 2>/dev/null)
  fi
  mkdir -p "$top" || bass_die 1 "cannot create $top"
  for dev in "${devs[@]}"; do
    # Read-only until an action needs to write (_rescue_top_rw). If the
    # volume is already mounted read-write elsewhere (e.g. the live desktop
    # automounted it), btrfs may refuse a read-only mount: then mount rw.
    if mount -o ro,subvolid=5 "$dev" "$top"; then
      R_TOP_RW=0
    elif mount -o subvolid=5 "$dev" "$top"; then
      R_TOP_RW=1
    else
      continue
    fi
    R_TOP_MOUNTED=1
    if _rescue_is_bass "$top"; then
      R_DEV="$dev"
      return 0
    fi
    umount "$top" || bass_die 1 "could not unmount $top"
    R_TOP_MOUNTED=0
  done
  bass_die 3 "no installed Bass system found${want:+ on $want}"
}

# _rescue_snapshots: "id<TAB>date<TAB>description" per snapper snapshot.
_rescue_xml_field() {
  local v
  v="$(sed -n "s#.*<$1>\\(.*\\)</$1>.*#\\1#p" "$2" 2>/dev/null | head -n 1)"
  v="${v//&lt;/<}"
  v="${v//&gt;/>}"
  v="${v//&quot;/\"}"
  v="${v//&apos;/\'}"
  v="${v//&amp;/&}"
  printf '%s' "${v//[[:cntrl:]]/ }"
}

_rescue_snapshots() {
  local top id info
  top="$(_rescue_top)"
  btrfs subvolume list "$top" |
    sed -nE 's#^ID [0-9]+ .* path @/\.snapshots/([0-9]+)/snapshot$#\1#p' | sort -n |
    while read -r id; do
      info="$top/@/.snapshots/$id/info.xml"
      printf '%s\t%s\t%s\n' "$id" "$(_rescue_xml_field date "$info")" "$(_rescue_xml_field description "$info")"
    done
}

_rescue_list() {
  local snaps
  snaps="$(_rescue_snapshots)" || bass_die 1 "could not list subvolumes on $R_DEV"
  if ((R_JSON)); then
    jq -cRn --arg dev "$R_DEV" \
      '{device: $dev, snapshots: [inputs | select(length > 0) | split("\t")
        | {id: (.[0] | tonumber), date: .[1], description: (.[2] // "")}]}' <<<"$snaps"
  else
    echo "Bass system on $R_DEV. Snapshots:"
    printf 'ID\tDate\tDescription\n'
    [[ -n "$snaps" ]] && printf '%s\n' "$snaps"
    echo "Use: bass rescue set-default <ID>   to go back to one of them."
  fi
}

# _rescue_mount_root: mount @ of R_DEV on _rescue_rootmnt and its ESP (from
# the installed fstab) under it.
_rescue_mount_root() {
  local r spec mp
  r="$(_rescue_rootmnt)"
  mkdir -p "$r" || bass_die 1 "cannot create $r"
  mount -o subvol=@ "$R_DEV" "$r" || bass_die 1 "could not mount @ from $R_DEV"
  R_ROOT_MOUNTED=1
  read -r spec mp < <(awk '!/^[[:space:]]*#/ && ($2 == "/boot" || $2 == "/efi" || $2 == "/boot/efi") { print $1, $2; exit }' "$r/etc/fstab" 2>/dev/null)
  if [[ -n "${spec:-}" ]]; then
    if [[ "$spec" =~ ^((UUID|PARTUUID|LABEL)=[A-Za-z0-9_.-]+|/dev/[A-Za-z0-9._/-]+)$ ]]; then
      mkdir -p "$r$mp" && mount "$spec" "$r$mp" ||
        echo "bass-root: could not mount the boot partition ($spec on $mp)" >&2
    else
      echo "bass-root: unusual boot partition entry in fstab, not mounting it: $spec" >&2
    fi
  else
    echo "bass-root: no boot partition found in the installed fstab" >&2
  fi
}

_rescue_set_default() {
  local top snaps ts src new old newid
  top="$(_rescue_top)"
  snaps="$(_rescue_snapshots)" || bass_die 1 "could not list subvolumes on $R_DEV"
  cut -f1 <<<"$snaps" | grep -qx -- "$R_ID" || bass_die 2 "no such snapshot: $R_ID"
  src="$top/@/.snapshots/$R_ID/snapshot"
  ts="$(date +%Y%m%d-%H%M%S)"
  new="$top/@bass-restore-$ts"
  old="$top/@bass-broken-$ts"
  [[ -e "$new" || -e "$old" ]] && bass_die 1 "$new or $old already exists; try again in a second"
  _rescue_top_rw
  btrfs subvolume snapshot "$src" "$new" || bass_die 1 "could not copy snapshot $R_ID"
  # The copy has an empty placeholder where the nested .snapshots subvolume
  # was; the real history moves into the new @ so Limine and snapper keep it.
  if [[ -d "$top/@/.snapshots" ]]; then
    rmdir "$new/.snapshots" 2>/dev/null || true
    [[ -e "$new/.snapshots" ]] && bass_die 1 "unexpected files in $new/.snapshots; nothing was changed except the copy $new"
    mv "$top/@/.snapshots" "$new/.snapshots" || bass_die 1 "could not move the snapshot history; nothing was changed except the copy $new"
  fi
  if ! mv "$top/@" "$old"; then
    mv "$new/.snapshots" "$top/@/.snapshots" 2>/dev/null
    bass_die 1 "could not move the current system aside; nothing was changed except the copy $new"
  fi
  if ! mv "$new" "$top/@"; then
    # put everything back as it was: old @, then its snapshot history
    if mv "$old" "$top/@" && { [[ ! -d "$new/.snapshots" ]] || mv "$new/.snapshots" "$top/@/.snapshots"; }; then
      bass_die 1 "could not put the snapshot in place; the old system was put back (the unused copy is ${new##*/})"
    fi
    bass_die 1 "could not put the snapshot in place AND could not fully undo: check ${old##*/}, ${new##*/} and @ on $R_DEV by hand (bass rescue chroot will not work until @ exists)"
  fi
  newid="$(btrfs subvolume show "$top/@" | awk -F: '/Subvolume ID/ { gsub(/[[:space:]]/, "", $2); print $2; exit }')"
  if [[ "$newid" =~ ^[0-9]+$ ]]; then
    btrfs subvolume set-default "$newid" "$top" || echo "bass-root: could not set the Btrfs default subvolume (not needed for booting)" >&2
  fi
  echo "Snapshot $R_ID is now the system on $R_DEV."
  echo "The previous system was kept as ${old##*/} (remove it later with: sudo btrfs subvolume delete <mount>/${old##*/})."
  _rescue_mount_root
  if ! arch-chroot "$(_rescue_rootmnt)" limine-update; then
    echo "bass-root: limine-update failed in the restored system. If it does not boot, pick snapshot $R_ID in the boot menu's Snapshots list." >&2
    return 1
  fi
  echo "Boot entries updated. Reboot to use it."
}

_rescue_chroot() {
  _rescue_top_rw
  _rescue_mount_root
  echo "Opening a root shell inside the installed Bass system ($R_DEV). Type 'exit' when done."
  arch-chroot "$(_rescue_rootmnt)"
}

_rescue_report() {
  local d f newest=""
  d="$(_rescue_top)/@/var/lib/bass/reports"
  for f in "$d"/*.txt; do
    [[ -f "$f" ]] && newest="$f"
  done
  [[ -n "$newest" ]] || bass_die 3 "no saved boot report on $R_DEV"
  echo "Boot report ${newest##*/} from $R_DEV:"
  cat -- "$newest"
}

# _rescue_root <args>: entry point used by `bass-root rescue`.
_rescue_root() {
  _rescue_parse "$@" || exit 2
  _rescue_is_live || bass_die 2 "rescue only runs from the Bass USB stick (live system)"
  trap _rescue_cleanup EXIT
  _rescue_open "$R_DEVICE"
  case "$R_ACTION" in
    list) _rescue_list ;;
    set-default) _rescue_set_default ;;
    chroot) _rescue_chroot ;;
    report) _rescue_report ;;
  esac
}

# --- user half --------------------------------------------------------------

bass_rescue_main() {
  if ! _rescue_parse "$@"; then
    _rescue_usage
    return 2
  fi
  if ! _rescue_is_live; then
    echo "bass: rescue only runs from the Bass USB stick (live system); on an installed system use 'bass snapshot'" >&2
    return 2
  fi
  local -a args=("$R_ACTION")
  [[ -n "$R_DEVICE" ]] && args+=(--device "$R_DEVICE")
  ((R_JSON)) && args+=(--json)
  ((R_HAVE_ID)) && args+=("$R_ID")
  bass_root rescue "${args[@]}"
}
