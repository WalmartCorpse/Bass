#!/usr/bin/env bash
# ci-check-conflicts.sh <dir-with-built-packages>
# For every file in each built bass-* package, `pacman -F` must find no owner
# outside the packages built here; otherwise pacman would abort the install
# with a file conflict. Needs the sync repos configured. Prints offenders and
# exits 1 if there are any.
set -euo pipefail

dir="${1:?usage: ci-check-conflicts.sh <package-dir>}"
if command -v bsdtar >/dev/null 2>&1; then tarcmd=bsdtar; else tarcmd=tar; fi

pacman -Fy >/dev/null

shopt -s nullglob
pkgs=("$dir"/*.pkg.tar*)
[ ${#pkgs[@]} -gt 0 ] || { echo "no packages in $dir" >&2; exit 1; }

# Names of every package built here (these may own files; nobody else may).
own=" "
for p in "${pkgs[@]}"; do
  n="$("$tarcmd" -xOf "$p" .PKGINFO | awk -F' = ' '$1=="pkgname" {print $2; exit}')"
  own+="$n "
done

rc=0
for p in "${pkgs[@]}"; do
  n="$("$tarcmd" -xOf "$p" .PKGINFO | awk -F' = ' '$1=="pkgname" {print $2; exit}')"
  [[ "$n" == bass-* ]] || continue
  while IFS= read -r f; do
    [[ -n "$f" && "$f" != */ && "$f" != .* ]] || continue
    owners="$(pacman -F -q -- "$f" 2>/dev/null || true)"
    while IFS= read -r o; do
      [ -n "$o" ] || continue
      o="${o##*/}"   # repo/name -> name
      if [[ "$own" != *" $o "* ]]; then
        echo "file conflict: /$f in $n is owned by $o"
        rc=1
      fi
    done <<<"$owners"
  done < <("$tarcmd" -tf "$p")
done
exit "$rc"
