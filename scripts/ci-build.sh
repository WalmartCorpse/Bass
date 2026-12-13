#!/usr/bin/env bash
# ci-build.sh <outdir>
# Build every package dir that exists (packages/aur/* and packages/bass-*) with
# makepkg as the non-root user "builder", into <outdir>. Runs as root inside the
# archlinux container. If BASS_SIGN_KEY_ID is set, packages and the repo db are
# signed with that key (already imported into builder's gpg home).
# Each finished package is added to a local repo so later packages can depend on
# earlier ones.
set -euo pipefail

out=${1:?usage: ci-build.sh <outdir>}
src=$(pwd)
mkdir -p "$out"
out=$(cd "$out" && pwd)
chown builder: "$out"

sign=()
if [ -n "${BASS_SIGN_KEY_ID:-}" ]; then
  sign=(--sign --key "$BASS_SIGN_KEY_ID")
fi

# Let builder write only to its own build copy and the output dir.
work=$(mktemp -d)
chown builder: "$work"

local_repo_ready=0
shopt -s nullglob
dirs=("$src"/packages/aur/*/ "$src"/packages/bass-*/)
for d in "${dirs[@]}"; do
  d=${d%/}
  [ -f "$d/PKGBUILD" ] || continue
  name=$(basename "$d")
  echo "::group::build $name"
  cp -a "$d" "$work/$name"
  chown -R builder: "$work/$name"
  su builder -c "cd '$work/$name' && PKGDEST='$out' makepkg --syncdeps --noconfirm --needed --cleanbuild ${sign[*]}"
  echo "::endgroup::"

  # Make the package visible to the next builds.
  for p in "$out"/*.pkg.tar.zst; do
    su builder -c "repo-add '$out/bass-local.db.tar.zst' '$p'" >/dev/null 2>&1 || true
  done
  if [ "$local_repo_ready" -eq 0 ]; then
    printf '\n[bass-local]\nSigLevel = Optional TrustAll\nServer = file://%s\n' "$out" >> /etc/pacman.conf
    local_repo_ready=1
  fi
  pacman -Sy --noconfirm >/dev/null
done

# Drop the helper local repo db from the output; the real db is made at publish time.
rm -f "$out"/bass-local.db* "$out"/bass-local.files*
ls -l "$out"
