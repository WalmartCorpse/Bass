#!/usr/bin/env bash
# bass report collect|show|status|payload|rollback|boot-begin|boot-ok|initrd
# shellcheck shell=bash
#
# Design (spec: "Boot crash report"). The owner photographs the screen with a
# phone and sends it to Claude, so the report is plain text that fits one
# screen, plus a QR holding the gzip+base64 of a fuller log.
#
#  - Boot markers. bass-boot-begin.service (early boot) runs `boot-begin`:
#    if /var/lib/bass/boot-in-progress is still there from an earlier boot,
#    that boot never reached a graphical session, so the report for `journalctl
#    -b -1` is saved to /var/lib/bass/reports/<timestamp>.txt and the flag file
#    previous-boot-failed is written. Then the marker is rewritten with the
#    current kernel boot id. bass-boot-ok.service (run by a timer) runs `boot-ok`
#    once an active graphical user session exists, removes the marker and stops
#    the timer. The marker holds the boot id so `status` can tell "marker of
#    the boot that is running now" from "marker left by a boot that failed".
#  - Secrets: every journal line is filtered through _report_drop_secrets
#    before anything else sees it, so neither the screen lines nor the QR
#    payload (built only from filtered data) can contain them. The pattern
#    list is deliberately broad; a false positive just hides a line.
#  - Layout, code: see _report_build. The code is the first 8 hex digits of the
#    sha256 of everything after the first line, uppercased.
#  - QR: only the filtered, de-duplicated log goes into the payload, oldest
#    lines dropped first until gzip+base64 fits the byte budget (2900 by
#    default, the most a QR can hold in practice). The image is only drawn
#    where it fits the terminal (`show --qr-rows`).
#  - Rollback (option 1) has no privileged restore (see snapshot.sh): it runs
#    `bass snapshot restore <id>` for the newest snapshot older than the last
#    update, which prints the boot-menu instructions.
#  - initrd: the report for a boot that stopped inside the initramfs (Bass
#    uses mkinitcpio's systemd hook; its emergency shell only says "root
#    account is locked"). The mkinitcpio hook bass-report (bass-settings)
#    puts bin/bass, common.sh, this file and the programs in its
#    _bass_report_bins into the image, plus an emergency/rescue.service
#    drop-in that runs `bass report initrd --screen` before sulogin. Nothing
#    is saved (/var is not mounted) and nothing is interactive: sulogin's own
#    prompt keeps the screen, so the root shell is never delayed or unlocked.
#    It shows the failed units, root=/rootflags= from the kernel line, whether
#    the root device exists, what is mounted on /sysroot, the error lines, the
#    block devices and the rescue-USB hint.

BASS_REPORT_COLS="${BASS_REPORT_COLS:-100}"
BASS_REPORT_MAXLINES=15
BASS_REPORT_QR_BYTES=2900

# Lines matching any of these (case-insensitive) are dropped: Wi-Fi keys,
# passwords, tokens, secrets, auth headers, cookies.
BASS_REPORT_SECRET_RE='psk=|password|passwd|token|secret|key=|wpa|authorization|cookie'

# Known-noisy error sources that say nothing about why a boot failed.
BASS_REPORT_NOISE_RE='ACPI BIOS Error|ACPI Error|gkr-pam|pcieport.*AER|Bluetooth: hci0: (Opcode|Failed)|xdg-desktop-portal'

_report_drop_secrets() {
  grep -viE -- "$BASS_REPORT_SECRET_RE" || true
}

# _report_mktemp: temp file, preferring /run (writable even when / is read-only).
_report_mktemp() {
  mktemp -p "$(bass_path /run)" 2>/dev/null || mktemp
}

_report_dir() { bass_path /var/lib/bass; }

_report_boot_id() { tr -d '\n' </proc/sys/kernel/random/boot_id 2>/dev/null; }

# _report_log <boot>: filtered, de-duplicated error lines (full width), oldest first.
_report_log() {
  timeout 15 journalctl -b "$1" -p err --no-pager -o short-monotonic 2>/dev/null |
    { grep -vE '^(-- |[[:space:]])' || true; } | # headers and continuation lines (can carry multi-line secrets)
    _report_drop_secrets |
    { grep -vE -- "$BASS_REPORT_NOISE_RE" || true; } |
    awk '{ k = $0; sub(/^\[ *[0-9.]+\] /, "", k); gsub(/\[[0-9]+\]/, "", k); if (!seen[k]++) print }'
}

# _report_failed <boot>: comma-separated failed units.
_report_failed() {
  {
    if [[ "$1" == 0 ]]; then
      timeout 10 systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}'
    fi
    # Unit names cannot carry secrets, so this list is not secret-filtered.
    timeout 15 journalctl -b "$1" -p warning --no-pager -o cat -g 'Failed with result' 2>/dev/null |
      grep -oE '[A-Za-z0-9:_.@\\-]+\.(service|mount|socket|target|timer|path|swap|automount): Failed with result' |
      sed 's/: Failed with result$//'
  } | awk 'NF && !seen[$0]++' | paste -sd, - | sed "s/,/, /g"
}

# _report_last_update: print "<iso-timestamp>\t<count>\t<names, comma separated>"
# for the newest pacman transaction; nothing if there is no log.
_report_last_update() {
  local log
  log="$(bass_path /var/log/pacman.log)"
  [[ -r "$log" ]] || return 0
  awk '
    /\[ALPM\] transaction started/ { ts = substr($1, 2, 19); n = 0; delete names; started = 1; next }
    started && /\[ALPM\] (upgraded|installed|removed|reinstalled|downgraded) / {
      n++; names[n] = $4
    }
    END {
      if (!started) exit
      list = ""
      for (i = 1; i <= n && i <= 5; i++) list = list (i > 1 ? ", " : "") names[i]
      if (n > 5) list = list "…"
      printf "%s\t%d\t%s\n", ts, n, list
    }' "$log"
}

_report_kernel() {
  local k=""
  if [[ "$1" != 0 ]]; then
    k="$(timeout 15 journalctl -b "$1" -k --no-pager -o cat -g '^Linux version ' 2>/dev/null | awk 'NR==1{print $3}')"
  fi
  printf '%s' "${k:-$(uname -r)}"
}

# _report_nvidia <boot>: driver version. For the running boot ask nvidia-smi
# (with a timeout); for an earlier boot (and never from boot-begin, which runs
# before sysinit and must not touch the GPU) read the "NVRM: ... Kernel Module
# <version>" line of that boot's journal.
_report_nvidia() {
  local v=""
  if [[ "$1" == 0 ]]; then
    v="$(timeout 5 nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1)"
  else
    v="$(timeout 15 journalctl -b "$1" -k --no-pager -o cat -g 'NVRM: load' 2>/dev/null |
      sed -nE 's/.*Kernel Module( for [^ ]+)? +([0-9]+(\.[0-9]+)+).*/\2/p' | head -1)"
  fi
  printf '%s' "${v:-n/a (module not loaded)}"
}

_report_disks() {
  local p out="" line
  for p in / /boot /home; do
    line="$(timeout 5 findmnt -no FSTYPE,USE% "$p" 2>/dev/null | head -1)"
    out+="${out:+  }$p ${line:-not mounted}"
  done
  printf '%s' "$out"
}

# _report_build <boot> <outfile>
_report_build() {
  local boot="$1" out="$2" body ver build lu ts n names errs failed code
  # shellcheck disable=SC1090
  ver="$(. "$(bass_path /etc/os-release)" 2>/dev/null && printf '%s' "${VERSION_ID:-?}")"
  # shellcheck disable=SC1090
  build="$(. "$(bass_path /etc/os-release)" 2>/dev/null && printf '%s' "${BUILD_ID:-?}")"
  lu="$(_report_last_update)"
  if [[ -n "$lu" ]]; then
    IFS=$'\t' read -r ts n names <<<"$lu"
    lu="Last update ${ts%%T*}: $n packages ($names)"
  else
    lu="Last update unknown"
  fi
  failed="$(_report_failed "$boot")"
  _report_log "$boot" >"$out.full"
  errs="$(tail -n "$BASS_REPORT_MAXLINES" "$out.full" | cut -c1-"$BASS_REPORT_COLS")"
  body="Bass $ver build $build
Kernel $(_report_kernel "$boot")  NVIDIA $(_report_nvidia "$boot")
$lu
Failed: ${failed:-none}
Errors:
${errs:+$errs
}Disks: $(_report_disks)
[1] Roll back to last working snapshot  [2] Retry  [3] Terminal  [4] More log"
  code="$(_report_code "$body")"
  printf 'BASS BOOT REPORT  code %s\n%s\n' "$code" "$body" >"$out"
}

# _report_code <body>: first 8 hex digits of the body's sha256, uppercase.
_report_code() {
  printf '%s\n' "$1" | sha256sum | cut -c1-8 | tr 'a-f' 'A-F'
}

# --- initramfs ----------------------------------------------------------------
# Only bash builtins plus the programs in the hook's _bass_report_bins
# (tests/bats/report.bats runs this with nothing else on PATH).

# _report_initrd_cmdline: "root=... rootflags=... rootfstype=..." from the
# kernel line. Words are secret-filtered one by one (only these three are
# kept at all); a dropped one is named as hidden.
_report_initrd_cmdline() {
  local -a words=() kept=() hidden=()
  local w k
  local -A last=()
  read -r -a words <"$(bass_path /proc/cmdline)" 2>/dev/null || true
  # The last of each wins, as for the kernel; printed in a fixed order.
  for w in "${words[@]}"; do
    case "$w" in
      root=* | rootflags=* | rootfstype=*) last[${w%%=*}]="$w" ;;
    esac
  done
  for k in root rootflags rootfstype; do
    [[ -n "${last[$k]:-}" ]] || continue
    if _report_is_secret "${last[$k]}"; then hidden+=("$k="); else kept+=("${last[$k]}"); fi
  done
  printf '%s' "${kept[*]}"
  ((${#hidden[@]})) && printf '%s(%s hidden: looks like a secret)' "${kept[*]:+ }" "${hidden[*]}"
  return 0
}

# _report_is_secret <word>: true if the word matches BASS_REPORT_SECRET_RE.
_report_is_secret() {
  local rc=1
  shopt -s nocasematch
  [[ "$1" =~ $BASS_REPORT_SECRET_RE ]] && rc=0
  shopt -u nocasematch
  return "$rc"
}

# _report_initrd_rootdev <root=value>: does the device it names exist?
_report_initrd_rootdev() {
  local r="$1" p t
  case "$r" in
    UUID=*) p="/dev/disk/by-uuid/${r#UUID=}" ;;
    PARTUUID=*) p="/dev/disk/by-partuuid/${r#PARTUUID=}" ;;
    LABEL=*) p="/dev/disk/by-label/${r#LABEL=}" ;;
    PARTLABEL=*) p="/dev/disk/by-partlabel/${r#PARTLABEL=}" ;;
    /dev/*) p="$r" ;;
    *) printf 'unknown (root=%s)' "$r"; return 0 ;;
  esac
  if [[ -e "$(bass_path "$p")" ]]; then
    t="$(readlink "$(bass_path "$p")" 2>/dev/null)"
    t="${t:-$p}"
    printf 'found (%s)' "${t##*/}"
  else
    printf 'NOT FOUND (no %s)' "$p"
  fi
}

# _report_initrd_sysroot: what is mounted on /sysroot and whether it holds a system.
_report_initrd_sysroot() {
  local src mnt fs opts _rest o sub="" sr
  local -a ol
  [[ -r "$(bass_path /proc/mounts)" ]] || { printf 'unknown (no /proc/mounts)'; return 0; }
  while read -r src mnt fs opts _rest; do
    [[ "$mnt" == /sysroot ]] || continue
    IFS=, read -r -a ol <<<"$opts"
    for o in "${ol[@]}"; do [[ "$o" == subvol=* ]] && sub="$o"; done
    sr="$(bass_path /sysroot)"
    printf '%s %s%s - ' "$src" "$fs" "${sub:+ $sub}"
    if [[ -e "$sr/usr/lib/os-release" || -e "$sr/etc/os-release" ]]; then
      printf 'system found'
    else
      printf 'no system there (wrong subvolume or partition?)'
    fi
    return 0
  done <"$(bass_path /proc/mounts)"
  printf 'not mounted'
}

# _report_initrd_disks: "name size fstype" for every block device.
_report_initrd_disks() {
  local name size fs out=""
  while read -r name size fs; do
    [[ -n "$name" ]] || continue
    out+="${out:+  }$name $size${fs:+ $fs}"
  done < <(timeout 10 lsblk -rno NAME,SIZE,FSTYPE 2>/dev/null)
  printf '%s' "${out:-none found}"
}

# _report_initrd: print the initramfs report on stdout.
_report_initrd() {
  local screen=0 cmd root rootline failed errs body
  while (($#)); do
    case "$1" in
      --screen) screen=1; shift ;;
      *) bass_die 2 "usage: bass report initrd [--screen]" ;;
    esac
  done
  if ((screen)); then
    # The larger font is in the image only if terminus-font was installed.
    if compgen -G "$(bass_path /usr/share/kbd/consolefonts)/ter-v24b.*" >/dev/null; then
      setfont ter-v24b 2>/dev/null || true
    fi
    [[ -t 1 ]] && printf '\033[0;97;40m\033[2J\033[H'
  fi
  cmd="$(_report_initrd_cmdline)"
  root=""
  [[ " $cmd" =~ \ root=([^ ]+) ]] && root="${BASH_REMATCH[1]}"
  if [[ -n "$root" ]]; then
    rootline="Kernel line: $cmd
Root device: $(_report_initrd_rootdev "$root")"
  elif [[ -n "$cmd" ]]; then
    rootline="Kernel line: $cmd"
  else
    rootline="Kernel line: no root= (systemd looks for the root partition itself)"
  fi
  failed="$(_report_failed 0)"
  # Without "[ time] host " the key part of a message fits; the console is
  # 160+ columns at 1920 px wide even with the larger font.
  errs="$(_report_log 0 | tail -n "$BASS_REPORT_MAXLINES" | sed -E 's/^\[ *[0-9.]+\] [^ ]+ //' | cut -c1-160)"
  body="Bass $BASS_VERSION: stopped inside the initramfs, before the installed system started
Kernel $(uname -r)
Failed: ${failed:-none}
$rootline
/sysroot: $(_report_initrd_sysroot)
Errors:
${errs:+$errs
}Disks: $(_report_initrd_disks)
Fix: boot the Bass USB stick, open Konsole, run: bass rescue list  (repair: bass rescue chroot)
The \"root account is locked\" message below is expected here. Photograph this screen."
  printf 'BASS BOOT REPORT  code %s\n%s\n' "$(_report_code "$body")" "$body"
  # Back to the console's normal colours for sulogin's text.
  ((screen)) && [[ -t 1 ]] && printf '\033[0m'
  return 0
}

_report_collect() {
  local boot="" out=""
  while (($#)); do
    case "$1" in
      --boot) boot="${2:-}"; shift 2 ;;
      --out) out="${2:-}"; shift 2 ;;
      *) bass_die 2 "usage: bass report collect --boot <0|-1> --out <file>" ;;
    esac
  done
  [[ "$boot" =~ ^-?[0-9]+$ && -n "$out" ]] ||
    bass_die 2 "usage: bass report collect --boot <0|-1> --out <file>"
  mkdir -p "$(dirname "$out")" || bass_die 1 "cannot write $out"
  _report_build "$boot" "$out" || bass_die 1 "could not build report"
}

# _report_payload <file> [maxbytes]: gzip+base64 of the report plus the
# fuller log, oldest log lines dropped first until it fits.
_report_payload() {
  local f="$1" max="${2:-$BASS_REPORT_QR_BYTES}" full total lo hi mid enc
  full="$f.full"
  [[ -f "$f" ]] || bass_die 1 "no such report: $f"
  total=0
  [[ -f "$full" ]] && total="$(wc -l <"$full")"
  _enc() { # $1 = number of newest log lines to keep
    {
      cat "$f"
      if (($1 > 0)); then
        echo "--- log ---"
        tail -n "$1" "$full"
      fi
    } | gzip -9n | base64 -w0
  }
  lo=0 hi="$total"
  enc="$(_enc 0)"
  # Largest keep-count (lo..hi) whose payload fits; 0 lines if even that is too big.
  while ((lo < hi)); do
    mid=$(((lo + hi + 1) / 2))
    if (($(_enc "$mid" | wc -c) <= max)); then lo="$mid"; else hi=$((mid - 1)); fi
  done
  enc="$(_enc "$lo")"
  printf '%s\n' "$enc"
}

_report_latest() {
  local d f
  d="$(_report_dir)/reports"
  f="$(find "$d" -maxdepth 1 -name '*.txt' 2>/dev/null | sort | tail -n 1)"
  printf '%s' "$f"
}

# _report_qr <file> <rows>: print a QR that fits in <rows> terminal lines.
_report_qr() {
  local f="$1" rows="$2" b img pl
  if ! command -v qrencode >/dev/null 2>&1; then
    echo "QR: unavailable (qrencode is not installed)"
    return 0
  fi
  for b in "$BASS_REPORT_QR_BYTES" 1800 1000 500 250; do
    pl="$(_report_payload "$f" "$b")"
    ((${#pl} <= b)) || continue
    img="$(qrencode -t UTF8 -m 1 -o - "$pl" 2>/dev/null)" || continue
    if (($(wc -l <<<"$img") <= rows)); then
      printf '%s\n' "$img"
      return 0
    fi
  done
  echo "QR: does not fit this screen"
}

_report_show() {
  local file="" last=0 qrrows=0 tmp="" n
  while (($#)); do
    case "$1" in
      --last) last=1; shift ;;
      --file) file="${2:-}"; shift 2 ;;
      --qr-rows) qrrows="${2:-0}"; shift 2 ;;
      *) bass_die 2 "usage: bass report show [--last] [--file <f>] [--qr-rows <n>]" ;;
    esac
  done
  if [[ -z "$file" ]]; then
    if ((last)); then
      file="$(_report_latest)"
      [[ -n "$file" ]] || bass_die 3 "no saved boot report"
    else
      tmp="$(_report_mktemp)" || bass_die 1 "mktemp failed"
      _report_build 0 "$tmp" || bass_die 1 "could not build report"
      file="$tmp"
    fi
  fi
  [[ -f "$file" ]] || bass_die 1 "no such report: $file"
  if [[ "$qrrows" =~ ^[0-9]+$ ]] && ((qrrows > 0)); then
    n="$(wc -l <"$file")"
    head -n $((n - 1)) "$file"
    _report_qr "$file" "$qrrows"
    tail -n 1 "$file"
  else
    cat "$file"
  fi
  [[ -z "$tmp" ]] || rm -f "$tmp" "$tmp.full"
}

_report_status() {
  local id marker failed=false rep code=null
  marker="$(_report_dir)/boot-in-progress"
  id="$(_report_boot_id)"
  # Stale marker (not this boot's): the earlier boot failed and begin has not run yet.
  if [[ -f "$marker" && "$(cat "$marker" 2>/dev/null)" != "$id" ]]; then failed=true; fi
  [[ -f "$(_report_dir)/previous-boot-failed" ]] && failed=true
  rep="$(_report_latest)"
  [[ -n "$rep" ]] && code="$(head -1 "$rep" 2>/dev/null | awk '{print $NF}')"
  [[ -n "$code" ]] || code=null
  if [[ -n "$rep" && "$code" != null ]]; then
    bass_json previous_boot_failed "$failed" report "$rep" code:str "$code"
  elif [[ -n "$rep" ]]; then
    bass_json previous_boot_failed "$failed" report "$rep" code null
  else
    bass_json previous_boot_failed "$failed" report null code null
  fi
}

# rollback: newest snapshot older than the last update -> bass snapshot restore <id>.
_report_rollback() {
  local lu ts snaps id
  [[ -r "$(bass_path /var/log/pacman.log)" ]] ||
    bass_die 3 "rollback is not available: /var/log/pacman.log is missing (is /var mounted?)"
  lu="$(_report_last_update)"
  [[ -n "$lu" ]] || bass_die 3 "no package update found in the pacman log"
  ts="${lu%%$'\t'*}"
  # shellcheck disable=SC1091
  . "${BASS_LIB:-/usr/lib/bass}/snapshot.sh"
  snaps="$(_snapshot_list_json)" ||
    bass_die 3 "rollback is not available: snapshots could not be read (is /.snapshots mounted?)"
  id="$(jq -r --arg ts "$ts" '[.snapshots[] | select(.date < $ts)] | max_by(.date) | .id // empty' <<<"$snaps")"
  [[ -n "$id" ]] || bass_die 3 "no snapshot older than the last update ($ts)"
  echo "Last working snapshot: $id (before the update at $ts)"
  "${BASS_CMD:-bass}" snapshot restore "$id"
}

_report_boot_begin() {
  local d marker id ts rep
  d="$(_report_dir)"
  marker="$d/boot-in-progress"
  id="$(_report_boot_id)"
  mkdir -p "$d/reports" || bass_die 1 "cannot create $d"
  if [[ -f "$marker" ]]; then
    ts="$(date +%Y-%m-%dT%H-%M-%S)"
    rep="$d/reports/$ts.txt"
    # Report files 0640 (group wheel below); the marker and flag stay 0644 so the
    # user-side `bass report status` can read them.
    if (umask 027 && _report_build -1 "$rep"); then
      # Readable by the wheel group only (the owner runs `bass report show --last`).
      chgrp wheel "$rep" "$rep.full" 2>/dev/null || true
      (umask 022 && printf '%s\n' "$rep" >"$d/previous-boot-failed") &&
        chmod 644 "$d/previous-boot-failed"
    fi
  else
    rm -f "$d/previous-boot-failed"
  fi
  (umask 022 && printf '%s\n' "$id" >"$marker") && chmod 644 "$marker"
}

# boot-ok: only counts once an active graphical user session exists.
_report_graphical_session() {
  local f
  for f in "$(bass_path /run/systemd/sessions)"/*; do
    [[ -f "$f" && "$f" != *.ref ]] || continue
    awk -F= '$1=="STATE"&&$2=="active"{s=1} $1=="CLASS"&&$2=="user"{c=1} $1=="TYPE"&&($2=="wayland"||$2=="x11"){t=1} END{exit !(s&&c&&t)}' "$f" && return 0
  done
  return 1
}

_report_boot_ok() {
  local marker
  marker="$(_report_dir)/boot-in-progress"
  if [[ -f "$marker" ]]; then
    _report_graphical_session || return 0
    rm -f "$marker"
  fi
  systemctl stop --no-block bass-boot-ok.timer >/dev/null 2>&1 || true
}

# boot-shutdown: ExecStop of bass-boot-reached.service. A clean shutdown after
# graphical.target was reached counts as a good boot. Only while the system is
# really stopping (not on a manual stop or isolate).
_report_boot_shutdown() {
  [[ "$(systemctl is-system-running 2>/dev/null)" == stopping ]] || return 0
  rm -f "$(_report_dir)/boot-in-progress"
}

# boot-ok-session: user-side; asks the root helper to clear the marker.
_report_boot_ok_session() {
  # Only wheel members are allowed by polkit without a password; for anyone
  # else the call would raise an admin-password prompt at login.
  [[ " $(id -nG) " == *" wheel "* ]] || return 0
  bass_root boot-ok
}

bass_report_main() {
  local action="${1:-}"
  shift || true
  case "$action" in
    collect) _report_collect "$@" ;;
    show) _report_show "$@" ;;
    status) _report_status ;;
    payload)
      local f="" max=""
      while (($#)); do
        case "$1" in
          --file) f="${2:-}"; shift 2 ;;
          --max) max="${2:-}"; shift 2 ;;
          *) bass_die 2 "usage: bass report payload --file <f> [--max <bytes>]" ;;
        esac
      done
      [[ -n "$f" ]] || bass_die 2 "usage: bass report payload --file <f> [--max <bytes>]"
      _report_payload "$f" "${max:-$BASS_REPORT_QR_BYTES}"
      ;;
    rollback) _report_rollback ;;
    boot-begin) _report_boot_begin ;;
    boot-ok) _report_boot_ok ;;
    boot-ok-session) _report_boot_ok_session ;;
    boot-shutdown) _report_boot_shutdown ;;
    initrd) _report_initrd "$@" ;;
    *)
      echo "Usage: bass report collect --boot <0|-1> --out <file> | show [--last] | status [--json] | payload --file <f> | rollback" >&2
      return 2
      ;;
  esac
}
