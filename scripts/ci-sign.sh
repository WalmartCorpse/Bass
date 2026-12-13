#!/usr/bin/env bash
# ci-sign.sh <outdir>
# Sign every package in <outdir> and build the signed repo database. Runs only
# after all build code has finished. Needs env BASS_SIGNING_KEY (armored secret
# key) and BASS_SIGNING_KEY_ID. The key lives in a throwaway GNUPGHOME that is
# deleted on exit.
set -euo pipefail

out=${1:?usage: ci-sign.sh <outdir>}
: "${BASS_SIGNING_KEY:?}" "${BASS_SIGNING_KEY_ID:?}"

GNUPGHOME=$(mktemp -d)
export GNUPGHOME
chmod 700 "$GNUPGHOME"
trap 'gpgconf --kill gpg-agent 2>/dev/null || true; rm -rf "$GNUPGHOME"' EXIT

printf '%s' "$BASS_SIGNING_KEY" | gpg --batch --import
gpg --list-secret-keys --keyid-format long "$BASS_SIGNING_KEY_ID" >/dev/null

cd "$out"
shopt -s nullglob
# GitHub release assets cannot contain ':' (epoch versions such as
# proton-ge-custom-bin-1:GE_Proton...); it would rename them and pacman would
# 404. Rename first: repo-add records the new file name, pacman downloads by
# it, and the version itself lives inside the package.
for p in ./*:*.pkg.tar.zst; do
  mv -- "$p" "${p//:/.}"
done
pkgs=(./*.pkg.tar.zst)
[ ${#pkgs[@]} -gt 0 ] || { echo "no packages to sign" >&2; exit 1; }
for p in "${pkgs[@]}"; do
  rm -f "$p.sig"
  gpg --batch --yes --detach-sign --no-armor --local-user "$BASS_SIGNING_KEY_ID" --output "$p.sig" "$p"
done

rm -f bass.db* bass.files*
repo-add --sign --key "$BASS_SIGNING_KEY_ID" bass.db.tar.zst "${pkgs[@]}"

# release assets cannot be symlinks: publish the plain names too
for n in db files; do
  cp --remove-destination "bass.$n.tar.zst" "bass.$n"
  cp --remove-destination "bass.$n.tar.zst.sig" "bass.$n.sig"
done
ls -l
