#!/usr/bin/env bash
# ci-check-conflicts.sh <dir-with-built-packages>
# For every file in each built bass-* package, `pacman -F` must find no owner
# outside the packages built here; otherwise pacman would abort the install
# with a file conflict. Needs the sync repos configured. Prints offenders and
# exits 1 if there are any.
#
# ci-build.sh adds a throwaway file:// [bass-local] repo to pacman.conf and
# deletes its databases afterwards, which would make `pacman -Fy` fail, so this
# runs against a temporary copy of pacman.conf without that section. (Our own
# packages are excluded via the owner list below anyway.)
set -euo pipefail

dir="${1:?usage: ci-check-conflicts.sh <package-dir>}"
conf_in="${BASS_PACMAN_CONF:-/etc/pacman.conf}"
syncdir="${BASS_PACMAN_SYNC_DIR:-/var/lib/pacman/sync}"
if command -v bsdtar >/dev/null 2>&1; then tarcmd=bsdtar; else tarcmd=tar; fi

shopt -s nullglob
pkgs=("$dir"/*.pkg.tar*)
[ ${#pkgs[@]} -gt 0 ] || { echo "no packages in $dir" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# drop the [bass-local] section (up to the next [section])
awk '/^\[/ { skip = ($0 == "[bass-local]") } !skip' "$conf_in" >"$tmp/pacman.conf"
pacman_() { pacman --config "$tmp/pacman.conf" "$@"; }

pacman_ -Fy >/dev/null
files_dbs=("$syncdir"/*.files)
[ ${#files_dbs[@]} -gt 0 ] || { echo "no .files databases in $syncdir after pacman -Fy" >&2; exit 1; }

pkgname_of() { "$tarcmd" -xOf "$1" .PKGINFO | awk -F' = ' '$1=="pkgname" {print $2; exit}'; }

provides_of() { "$tarcmd" -xOf "$1" .PKGINFO | awk -F' = ' '$1=="provides" {print $2}' | sed 's/[<>=].*//'; }

# Names of every package built here (these may own files; nobody else may),
# plus the names they provide (bass-meta depends on proton-ge-custom, which
# proton-ge-custom-bin provides): those are satisfied here, not by a repo.
own=" "
for p in "${pkgs[@]}"; do
  own+="$(pkgname_of "$p") "
  while read -r n; do [ -n "$n" ] && own+="$n "; done < <(provides_of "$p")
done

# Only packages that a Bass install actually pulls in can conflict: the ISO
# package list plus the depends of everything built here, resolved with all
# their dependencies. Packages that merely exist in a repo (e.g. a different
# zsh config) are irrelevant.
list="${BASS_INSTALL_LIST:-$(dirname "$0")/../iso/packages.x86_64}"
want=()
if [ -f "$list" ]; then
  while read -r n; do want+=("$n"); done < <(sed -e 's/#.*//' -e 's/[[:space:]]//g' "$list" | grep -v '^$')
fi
for p in "${pkgs[@]}"; do
  while read -r n; do want+=("$n"); done < <("$tarcmd" -xOf "$p" .PKGINFO | awk -F' = ' '$1=="depend" {print $2}' | sed 's/[<>=].*//')
done
targets=()
for n in "${want[@]}"; do [[ "$own" == *" $n "* ]] || targets+=("$n"); done
installed=" "
if [ ${#targets[@]} -gt 0 ]; then
  mapfile -t targets < <(printf '%s\n' "${targets[@]}" | sort -u)
  resolved="$(pacman_ -Sp --print-format '%n' -- "${targets[@]}")" \
    || { echo "could not resolve the install set with pacman -Sp" >&2; exit 1; }
  installed+="$(tr '\n' ' ' <<<"$resolved") "
fi

# Collect every file of each bass-* package: absolute path -> our package.
declare -A origin=()
for p in "${pkgs[@]}"; do
  n="$(pkgname_of "$p")"
  [[ "$n" == bass-* ]] || continue
  listing="$("$tarcmd" -tf "$p")"   # a tar failure aborts here (set -e)
  while IFS= read -r f; do
    [[ -n "$f" && "$f" != */ && "$f" != .* ]] || continue   # dirs, .PKGINFO, .MTREE, ...
    origin["/$f"]="$n"
  done <<<"$listing"
done
if [ ${#origin[@]} -eq 0 ]; then
  echo "no files collected from bass-* packages in $dir" >&2
  exit 1
fi

# One pacman -F call for all paths. Exit 1 only means "nothing found"; any
# other failure (e.g. a missing files database) must fail the job.
rc=0
pacman_ -F --machinereadable -- "${!origin[@]}" >"$tmp/out" 2>"$tmp/err" || rc=$?
if [ "$rc" -gt 1 ] || { [ "$rc" -eq 1 ] && [ -s "$tmp/err" ]; }; then
  echo "pacman -F failed (exit $rc):" >&2
  cat "$tmp/err" >&2
  exit 1
fi

# machine-readable: repo \0 pkgname \0 pkgver \0 path
bad=0
while IFS=$'\t' read -r _ owner _ path; do
  [ -n "$owner" ] || continue
  [[ "$path" == /* ]] || path="/$path"
  [[ -n "${origin[$path]:-}" ]] || continue
  if [[ "$own" != *" $owner "* && "$installed" == *" $owner "* ]]; then
    echo "file conflict: $path in ${origin[$path]} is owned by $owner"
    bad=1
  fi
done < <(tr '\0' '\t' <"$tmp/out")
exit "$bad"
