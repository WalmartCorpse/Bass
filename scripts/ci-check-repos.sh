#!/usr/bin/env bash
# ci-check-repos.sh
# Run with the CachyOS v3 + Arch repos configured (pacman -Sy already done), from
# the repo root, as a user that can run makepkg --printsrcinfo.
#  1. Every bass-meta dependency that this repo does not build must exist
#     (pacman -Si). Fails listing the missing names.
#  2. linux-cachyos and linux-cachyos-nvidia-open must share a version base
#     (pkgver, ignoring pkgrel), so the NVIDIA module matches the kernel.
#  3. linux-cachyos-nvidia-open must depend on linux-cachyos=<version>, so
#     pacman cannot upgrade one without the other.
set -euo pipefail

# Names built by this repo: package names plus everything they provide.
built=$(
  for d in packages/aur/*/ packages/bass-*/; do
    [ -f "$d/PKGBUILD" ] || continue
    (cd "$d" && makepkg --printsrcinfo) | awk -F' = ' '
      $1 ~ /^[ \t]*pkgname$/ { print $2 }
      $1 ~ /^[ \t]*provides$/ { sub(/[=<>].*/, "", $2); print $2 }'
  done | sort -u
)
# bass-* names that later tasks add are built here too, once their dir exists.

deps=$(cd packages/bass-meta && makepkg --printsrcinfo | awk -F' = ' '$1 ~ /^[ \t]*depends$/ { print $2 }' | sort -u)

missing=()
while IFS= read -r dep; do
  [ -n "$dep" ] || continue
  if grep -qxF -- "$dep" <<<"$built"; then continue; fi
  case "$dep" in bass-*) continue ;; esac   # not written yet; built by this repo later
  if ! pacman -Si "$dep" >/dev/null 2>&1; then
    missing+=("$dep")
  fi
done <<<"$deps"

rc=0
if [ ${#missing[@]} -gt 0 ]; then
  echo "bass-meta dependencies not found in the configured repos:" >&2
  printf '  %s\n' "${missing[@]}" >&2
  rc=1
fi

kver=$(pacman -Si linux-cachyos | awk -F': *' '$1 ~ /^Version/ { print $2; exit }')
nver=$(pacman -Si linux-cachyos-nvidia-open | awk -F': *' '$1 ~ /^Version/ { print $2; exit }')
echo "linux-cachyos $kver, linux-cachyos-nvidia-open $nver"
if [ "${kver%-*}" != "${nver%-*}" ]; then
  echo "linux-cachyos ($kver) and linux-cachyos-nvidia-open ($nver) have different version bases" >&2
  rc=1
fi
ndeps=$(pacman -Si linux-cachyos-nvidia-open | awk -F': *' '$1 ~ /^Depends On/ { print $2; exit }')
case " $ndeps " in
  *" linux-cachyos="*) ;;
  *)
    echo "linux-cachyos-nvidia-open does not depend on linux-cachyos= (Depends On: $ndeps)" >&2
    rc=1
    ;;
esac
exit "$rc"
