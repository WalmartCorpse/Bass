#!/usr/bin/env bash
# ci-build-job.sh
# Everything the CI build job does inside the archlinux container, run from the
# repo root (mounted at /work by the workflow). Runs as root.
set -euo pipefail

export GITHUB_WORKSPACE=${GITHUB_WORKSPACE:-$(pwd)}
cd "$GITHUB_WORKSPACE"

# Inside docker pacman 7's hook sandbox cannot isolate the network
# ("could not isolate the network (Operation not permitted)"), so every hook
# fails. This container is throwaway and unprivileged, so turn the sandbox off
# rather than granting docker extra privileges. DisableSandbox is the umbrella
# option (pacman >= 7.0); the narrower ones cover newer pacman. Unknown
# directives only produce a warning.
sed -i '/^\[options\]/a DisableSandbox\nDisableSandboxNetwork\nDisableSandboxFilesystem' /etc/pacman.conf
grep -qE '^DisableSandbox(Network)?$' /etc/pacman.conf || {
  echo "failed to disable the pacman sandbox in /etc/pacman.conf" >&2
  exit 1
}

# steam and lib32-* live in [multilib]
sed -i '/^#\[multilib\]/{s/^#//;n;s/^#//}' /etc/pacman.conf
# the image's pacman.conf may not have the commented block: append it
grep -q '^\[multilib\]' /etc/pacman.conf ||
  printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >> /etc/pacman.conf
grep -A1 '^\[multilib\]' /etc/pacman.conf
# A mirror can be briefly out of sync (404 on one package): refresh the
# databases forcibly and retry once.
pacman -Syu --noconfirm --needed base-devel git sudo gnupg file \
  bats jq python python-pytest python-yaml python-pillow python-numpy nodejs imagemagick shellcheck ||
  { pacman -Syy && pacman -Syu --noconfirm --needed base-devel git sudo gnupg file \
    bats jq python python-pytest python-yaml python-pillow python-numpy nodejs imagemagick shellcheck; }

# CachyOS x86-64-v3 repos; method and file-name resolution in the script
scripts/ci-cachyos-repos.sh

useradd -m builder
echo 'builder ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/builder
chown -R builder: "$GITHUB_WORKSPACE"
git config --global --add safe.directory "$GITHUB_WORKSPACE"

shellcheck scripts/*.sh
make test

# bass-meta dependencies exist; kernel and NVIDIA module versions match
su builder -c "cd '$GITHUB_WORKSPACE' && scripts/ci-check-repos.sh"

scripts/ci-build.sh "$GITHUB_WORKSPACE/out"

# no bass-* file may collide with a file owned by another package
scripts/ci-check-conflicts.sh "$GITHUB_WORKSPACE/out"
