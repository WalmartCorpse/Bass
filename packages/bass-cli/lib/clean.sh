#!/usr/bin/env bash
# bass clean check [--json] [--notify] | run [--yes <item>...] - auto-cleanup
# that asks first (spec: "Auto-cleanup (asks first)").
# shellcheck shell=bash
#
# check  Looks, deletes nothing. Items:
#          pkgcache     old package downloads: everything but the newest 2
#                       versions of each package (kept for rollback), plus
#                       downloads of uninstalled packages (paccache dry run)
#          orphans      packages nothing needs any more (pacman -Qdtq)
#          journal      system log above 500 MB (recent boots are kept for
#                       the boot report)
#          shadercache  Steam shader caches of games that are no longer
#                       installed (no appmanifest_<id>.acf in any library)
#        Snapshots are not an item: snapper already keeps only the last 10.
#        --notify: one desktop notification if anything was found (the
#        monthly user timer bass-clean-reminder.timer runs this).
# run    Without --yes: asks "[y/N]" per item; anything but y/yes is no.
#        --yes <item>...: cleans exactly the named items (the Control Center
#        uses this after its own confirmation). --yes without items is an error.
#        Root items go through bass-root clean-pkgcache|clean-orphans|clean-journal.

BASS_CLEAN_ITEMS=(pkgcache orphans journal shadercache)
_CLEAN_JOURNAL_KEEP=$((500 * 1024 * 1024))

# _clean_bytes <"1.50 GiB"|"12.3 MiB"|"1.2G"|...>: print bytes (0 if unknown).
_clean_bytes() {
  local s="${1// /}" n
  s="${s%B}"
  s="${s%i}"
  [[ "$s" =~ ^([0-9]+(\.[0-9]+)?)([KMGT]?)$ ]] || { echo 0; return 0; }
  n="$(numfmt --from=iec --format=%.0f "${BASH_REMATCH[1]}${BASH_REMATCH[3]}" 2>/dev/null)" || n=0
  [[ "$n" =~ ^[0-9]+$ ]] || n=0
  echo "$n"
}

_clean_human() {
  numfmt --to=iec-i --suffix=B --format='%.1f' "$1" 2>/dev/null || echo "$1 bytes"
}

# --- items: _clean_<id>_scan prints "<bytes>\t<detail>" ---------------------

_clean_pkgcache_scan() {
  local out total=0 n=0 b line re='dry run: ([0-9]+) candidates? \(disk space saved: ([^)]*)\)'
  command -v paccache >/dev/null 2>&1 || { printf '0\tpaccache not installed\n'; return 0; }
  out="$(paccache -dk2 2>/dev/null; paccache -duk0 2>/dev/null)" || true
  while IFS= read -r line; do
    if [[ "$line" =~ $re ]]; then
      n=$((n + BASH_REMATCH[1]))
      b="$(_clean_bytes "${BASH_REMATCH[2]}")"
      total=$((total + b))
    fi
  done <<<"$out"
  printf '%s\t%s\n' "$total" "$n old package downloads"
}

# _clean_orphans_list: every package `pacman -Rns <orphans>` would remove
# (the orphans plus their own no-longer-needed dependencies), so the prompt
# shows exactly what bass-root clean-orphans removes.
_clean_orphans_list() {
  local o
  o="$(pacman -Qdtq 2>/dev/null)" || true
  [[ -n "$o" ]] || return 0
  # shellcheck disable=SC2086
  pacman -Rnsp --print-format '%n' $o 2>/dev/null || true
}

_clean_orphans_scan() {
  local list n total=0 line
  list="$(_clean_orphans_list)"
  if [[ -z "$list" ]]; then
    printf '0\tno unused packages\n'
    return 0
  fi
  n="$(wc -l <<<"$list")"
  # shellcheck disable=SC2086
  while IFS= read -r line; do
    [[ "$line" =~ ^Installed\ Size[[:space:]]*:[[:space:]]*(.*)$ ]] &&
      total=$((total + $(_clean_bytes "${BASH_REMATCH[1]}")))
  done < <(pacman -Qi $list 2>/dev/null)
  printf '%s\t%s\n' "$total" "$n unused packages: $(paste -sd ' ' <<<"$list")"
}

_clean_journal_scan() {
  local out used=0 extra
  out="$(journalctl --disk-usage 2>/dev/null)" || true
  [[ "$out" =~ take\ up\ ([0-9.]+[KMGT]?) ]] && used="$(_clean_bytes "${BASH_REMATCH[1]}")"
  extra=$((used - _CLEAN_JOURNAL_KEEP))
  ((extra > 0)) || extra=0
  printf '%s\t%s\n' "$extra" "system log uses $(_clean_human "$used"), keeping 500 MiB"
}

# _clean_steam_libraries: print each Steam library's steamapps dir (real path).
_clean_steam_libraries() {
  local r first="" vdf p
  for r in "${XDG_DATA_HOME:-$HOME/.local/share}/Steam" "$HOME/.steam/steam"; do
    if [[ -d "$(bass_path "$r")/steamapps" ]]; then
      first="$r"
      break
    fi
  done
  [[ -n "$first" ]] || return 0
  printf '%s\n' "$(bass_path "$first")/steamapps"
  vdf="$(bass_path "$first")/steamapps/libraryfolders.vdf"
  [[ -f "$vdf" ]] || return 0
  sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$vdf" | while IFS= read -r p; do
    [[ "$p" == "$first" || ! -d "$(bass_path "$p")/steamapps" ]] || printf '%s\n' "$(bass_path "$p")/steamapps"
  done
}

# _clean_stale_shadercaches: print shadercache/<id> dirs of uninstalled games.
_clean_stale_shadercaches() {
  local libs lib d id installed l
  libs="$(_clean_steam_libraries | sort -u)"
  [[ -n "$libs" ]] || return 0
  while IFS= read -r lib; do
    for d in "$lib"/shadercache/*/; do
      d="${d%/}"
      id="${d##*/}"
      # Non-Steam shortcuts have ids >= 2^31 and no appmanifest: not "uninstalled".
      if [[ ! -d "$d" || ! "$id" =~ ^[0-9]{1,10}$ ]] || ((10#$id >= 2147483648)); then
        continue
      fi
      installed=0
      while IFS= read -r l; do
        [[ -f "$l/appmanifest_$id.acf" ]] && { installed=1; break; }
      done <<<"$libs"
      ((installed)) || printf '%s\n' "$d"
    done
  done <<<"$libs"
}

_clean_shadercache_scan() {
  local dirs total=0 n=0 d b
  dirs="$(_clean_stale_shadercaches)"
  while IFS= read -r d; do
    [[ -n "$d" ]] || continue
    b="$(du -sb -- "$d" 2>/dev/null | cut -f1)"
    total=$((total + ${b:-0}))
    n=$((n + 1))
  done <<<"$dirs"
  printf '%s\t%s\n' "$total" "shader caches of $n uninstalled games"
}

# _clean_scan_all: print "<id>\t<bytes>\t<detail>" for every item.
_clean_scan_all() {
  local id
  for id in "${BASS_CLEAN_ITEMS[@]}"; do
    printf '%s\t%s\n' "$id" "$("_clean_${id}_scan")"
  done
}

_clean_check() {
  local json="$1" notify="$2" scan id bytes detail total=0 items="" found=0
  scan="$(_clean_scan_all)"
  while IFS=$'\t' read -r id bytes detail; do
    [[ "$bytes" =~ ^[0-9]+$ ]] || bytes=0
    [[ -n "$detail" ]] || detail="could not read"
    total=$((total + bytes))
    [[ "$id" == orphans && "$detail" != "no unused packages" ]] && found=1
    ((bytes > 0)) && found=1
    items+="${items:+,}{\"id\":\"$id\",\"bytes\":$bytes,\"detail\":$(jq -Rn --arg d "$detail" '$d')}"
  done <<<"$scan"
  if ((json)); then
    printf '{"items":[%s],"total_bytes":%s}\n' "$items" "$total"
  else
    while IFS=$'\t' read -r id bytes detail; do
      printf '%-12s %10s  %s\n' "$id" "$(_clean_human "$bytes")" "$detail"
    done <<<"$scan"
    echo "Total: $(_clean_human "$total"). Nothing was deleted. To clean up: bass clean run"
  fi
  if ((notify && found)) && command -v notify-send >/dev/null 2>&1; then
    notify-send --app-name=Bass --icon=edit-clear-all \
      "Bass cleanup: about $(_clean_human "$total") can be freed" \
      "Open Bass Control Center > Extras > Clean up, or run: bass clean run. Nothing is deleted without your OK." || true
  fi
  return 0
}

_clean_do() {
  local id="$1" d
  case "$id" in
    pkgcache | orphans | journal) bass_root "clean-$id" ;;
    shadercache)
      while IFS= read -r d; do
        [[ -n "$d" ]] && rm -rf -- "$d"
      done < <(_clean_stale_shadercaches)
      ;;
  esac
}

_clean_known() {
  local i
  for i in "${BASS_CLEAN_ITEMS[@]}"; do
    [[ "$i" == "$1" ]] && return 0
  done
  return 1
}

_clean_run() {
  local yes="$1"
  shift
  local -a want=("$@")
  local scan id bytes detail ans rc=0 w
  for w in "${want[@]}"; do
    _clean_known "$w" || { echo "bass clean: unknown item '$w' (${BASS_CLEAN_ITEMS[*]})" >&2; return 2; }
  done
  if ((yes)) && ((${#want[@]} == 0)); then
    echo "bass clean: --yes needs the items to clean, e.g. bass clean run --yes pkgcache" >&2
    return 2
  fi
  scan="$(_clean_scan_all)"
  while IFS=$'\t' read -r -u 3 id bytes detail; do
    # Never ask about (or clean) an item whose scan did not say what it is.
    [[ "$bytes" =~ ^[0-9]+$ && -n "$detail" ]] || { echo "  skipped $id (could not read its size)"; continue; }
    if ((${#want[@]})); then
      [[ " ${want[*]} " == *" $id "* ]] || continue
    fi
    if ((bytes == 0)) && [[ "$id" != orphans || "$detail" == "no unused packages" ]]; then
      continue
    fi
    if ((!yes)); then
      ans=""
      printf 'Clean %s (%s, %s)? [y/N] ' "$id" "$detail" "$(_clean_human "$bytes")"
      read -r ans || ans=""
      [[ "$ans" =~ ^([yY]|[yY][eE][sS])$ ]] || { echo "  skipped"; continue; }
    fi
    if _clean_do "$id"; then
      echo "  cleaned: $id"
    else
      echo "  could not clean $id" >&2
      rc=1
    fi
  done 3<<<"$scan"
  return "$rc"
}

bass_clean_main() {
  local json=0 notify=0 yes=0 a
  local -a args=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      --notify) notify=1 ;;
      --yes) yes=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    check) _clean_check "$json" "$notify" ;;
    run) _clean_run "$yes" "${args[@]:1}" ;;
    *)
      echo "Usage: bass clean check [--json] [--notify] | run [--yes <item>...]  (items: ${BASS_CLEAN_ITEMS[*]})" >&2
      return 2
      ;;
  esac
}
