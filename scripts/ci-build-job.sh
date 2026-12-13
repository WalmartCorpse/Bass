#!/usr/bin/env bash
# ci-build-job.sh
# Everything the CI build job does inside the archlinux container, run from the
# repo root (mounted at /work by the workflow). Runs as root.
set -euo pipefail

export GITHUB_WORKSPACE=${GITHUB_WORKSPACE:-$(pwd)}
cd "$GITHUB_WORKSPACE"

# steam and lib32-* live in [multilib]
sed -i '/^#\[multilib\]/{s/^#//;n;s/^#//}' /etc/pacman.conf
# the image's pacman.conf may not have the commented block: append it
grep -q '^\[multilib\]' /etc/pacman.conf ||
  printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >> /etc/pacman.conf
grep -A1 '^\[multilib\]' /etc/pacman.conf
pacman -Syu --noconfirm --needed base-devel git sudo gnupg \
  bats jq python python-pytest python-yaml shellcheck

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
