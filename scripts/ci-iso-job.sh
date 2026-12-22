#!/usr/bin/env bash
# ci-iso-job.sh <packages-dir> <out-dir> [work-dir]
# Builds the Bass ISO with mkarchiso. Runs as root in a PRIVILEGED archlinux
# container (mkarchiso chroots and mounts), from the repo root:
#   CI:    the `iso` job in .github/workflows/packages.yml (docker)
#   local: build-iso.sh (podman)
# <packages-dir> holds the Bass *.pkg.tar.zst files from the packages build,
# or bass-packages.tar (the `bass-packages` artifact of the same run: package
# file names can contain ':' (an epoch, e.g. proton-ge-custom-bin-1:...),
# which upload-artifact refuses, so CI ships them in one tar). They become the
# local build-time repo [bass] at file:///srv/bass-repo (see iso/pacman.conf).
# Output: <out-dir>/bass-1.4-x86_64.iso and bass-1.4-x86_64.iso.sha256.
set -euo pipefail

pkgs="${1:?usage: ci-iso-job.sh <packages-dir> <out-dir> [work-dir]}"
out="${2:?usage: ci-iso-job.sh <packages-dir> <out-dir> [work-dir]}"
work="${3:-/tmp/bass-iso-work}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ -f "$pkgs/bass-packages.tar" ]]; then
  tar -C "$pkgs" -xf "$pkgs/bass-packages.tar"
  rm -f "$pkgs/bass-packages.tar"
fi

shopt -s nullglob
files=("$pkgs"/*.pkg.tar.zst)
shopt -u nullglob
if ((${#files[@]} == 0)); then
  echo "no packages in $pkgs (download the bass-packages artifact first)" >&2
  exit 1
fi

# Same pacman setup as ci-build-job.sh: no hook sandbox in a container,
# [multilib] on, CachyOS v3 repos in front (the build host needs the CachyOS
# keyring and mirrorlists that iso/pacman.conf includes).
sed -i '/^\[options\]/a DisableSandbox\nDisableSandboxNetwork\nDisableSandboxFilesystem' /etc/pacman.conf
sed -i '/^#\[multilib\]/{s/^#//;n;s/^#//}' /etc/pacman.conf
grep -q '^\[multilib\]' /etc/pacman.conf ||
  printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >>/etc/pacman.conf
# python: scripts/ci-cachyos-repos.sh edits pacman.conf with it
pacman -Syu --noconfirm --needed archiso python
scripts/ci-cachyos-repos.sh

# Local [bass] repo from the build artifact
repo=/srv/bass-repo
rm -rf "$repo"
install -d "$repo"
cp -- "${files[@]}" "$repo/"
repo-add "$repo/bass.db.tar.zst" "$repo"/*.pkg.tar.zst
# Updates without reinstalling: once the owner has made the signing key
# (packages/bass-keyring, docs/SIGNING.md), the image carries Bass's public key
# and the [bass] repo on GitHub is switched on, so `pacman -Syu` (Control
# Center > Updates) updates Bass itself too. Without it the entry stays off.
if ls "$repo"/bass-keyring-[0-9]*.pkg.tar.zst >/dev/null 2>&1; then
  grep -qx 'bass-keyring' iso/packages.x86_64 || echo 'bass-keyring' >>iso/packages.x86_64
  sed -i -e 's/^#\[bass\]$/[bass]/' -e 's/^#SigLevel = Required$/SigLevel = Required/' \
    -e 's|^#Server = https://github.com/WalmartCorpse/bass/releases/download/repo$|Server = https://github.com/WalmartCorpse/bass/releases/download/repo|' \
    iso/airootfs/etc/pacman.conf
  grep -q '^\[bass\]' iso/airootfs/etc/pacman.conf || { echo "could not enable [bass] in the image" >&2; exit 1; }
  echo "signed Bass repo: enabled in the image"
fi
for p in bass-meta bass-cli bass-settings bass-branding; do
  ls "$repo/$p"-[0-9]*.pkg.tar.zst >/dev/null 2>&1 || { echo "package $p missing from $pkgs" >&2; exit 1; }
done

df -h "$work" "$out" 2>/dev/null || df -h
mkdir -p "$out"
# CachyOS mirrors are sometimes briefly out of sync (the database lists a
# package whose file or .sig is still 404), which fails pacstrap. Try up to
# 3 times, a few minutes apart, from a clean work dir.
ok=0
for try in 1 2 3; do
  rm -rf "$work" && mkdir -p "$work"
  if mkarchiso -v -r -w "$work" -o "$out" iso; then
    ok=1
    break
  fi
  echo "mkarchiso failed (try $try of 3)" >&2
  ((try < 3)) && sleep "${BASS_MIRROR_RETRY_WAIT:-180}"
done
((ok)) || { echo "mkarchiso failed 3 times" >&2; exit 1; }

iso="bass-1.4-x86_64.iso"
[[ -f "$out/$iso" ]] || { echo "mkarchiso did not produce $out/$iso" >&2; ls -la "$out" >&2; exit 1; }
(cd "$out" && sha256sum "$iso" >"$iso.sha256")
ls -la "$out"
cat "$out/$iso.sha256"
