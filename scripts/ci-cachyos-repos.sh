#!/usr/bin/env bash
# ci-cachyos-repos.sh
# Add the CachyOS x86-64-v3 repos to pacman inside the archlinux container.
# Method: CachyOS wiki "Adding CachyOS Repository" (manual install for x86-64-v3),
# https://wiki.cachyos.org/cachyos_repositories/how_to_add_cachyos_repo/
# Package file names are resolved at run time from the mirror index (the names on
# the wiki go stale). Deliberately NOT the cachyos-repo.sh auto-detect script: it
# picks the repo from the runner CPU (maybe v4); Bass must stay x86-64-v3.
# Env: CACHYOS_BASE overrides the mirror URL (used by tests).
set -euo pipefail

base=${CACHYOS_BASE:-https://mirror.cachyos.org/repo/x86_64/cachyos}
key=F3B607488DB35A47

# newest_pkg <index-file> <package-name>: newest "<name>-<ver>-any|x86_64.pkg.tar.zst"
newest_pkg() {
  grep -oE 'href="[^"/]*\.pkg\.tar\.zst"' "$1" | sed -e 's/^href="//' -e 's/"$//' |
    grep -E "^$2-[0-9][^/]*-[0-9]+-(any|x86_64)\.pkg\.tar\.zst$" | sort -V | tail -n 1
}

if [ "${1:-}" != "--resolve-only" ]; then
  pacman-key --init
  pacman-key --populate archlinux
  pacman-key --recv-keys "$key" --keyserver keyserver.ubuntu.com
  pacman-key --lsign-key "$key"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL "$base/" -o "$tmp/index.html"

files=()
for name in cachyos-keyring cachyos-mirrorlist cachyos-v3-mirrorlist; do
  f=$(newest_pkg "$tmp/index.html" "$name")
  if [ -z "$f" ]; then
    echo "could not find $name in $base/" >&2
    exit 1
  fi
  echo "using $f"
  files+=("$f")
done
[ "${1:-}" = "--resolve-only" ] && exit 0

for f in "${files[@]}"; do
  curl -fsSL "$base/$f" -o "$tmp/$f"
  curl -fsSL "$base/$f.sig" -o "$tmp/$f.sig"
done
# pacman -U checks each package against its .sig using the lsigned CachyOS key
pacman -U --noconfirm "${files[@]/#/$tmp/}"

# CachyOS sections go above [core] so they take priority (v3 first, then generic)
python - <<'PY'
import re
p = "/etc/pacman.conf"
blk = """[cachyos-v3]
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos-core-v3]
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos-extra-v3]
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos]
Include = /etc/pacman.d/cachyos-mirrorlist

"""
t = open(p).read()
# CachyOS v3 packages are tagged x86_64_v3; plain "auto" rejects them
t = re.sub(r"^#?\s*Architecture\s*=.*$", "Architecture = x86_64 x86_64_v3", t, count=1, flags=re.M)
t = re.sub(r"^\[core\]", lambda m: blk + "[core]", t, count=1, flags=re.M)
open(p, "w").write(t)
PY
grep -q '^\[cachyos-v3\]' /etc/pacman.conf
grep -q '^Architecture = x86_64 x86_64_v3$' /etc/pacman.conf
pacman -Syu --noconfirm || { pacman -Syy && pacman -Syu --noconfirm; }
grep -n '^\[' /etc/pacman.conf
