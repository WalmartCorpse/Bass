#!/usr/bin/env bash
# build-iso.sh [--packages DIR]
# Build out/bass-1.5-x86_64.iso on your own PC (Nobara/Fedora: podman), the
# same way CI does:
#   1. packages: scripts/ci-build-job.sh in an archlinux container (tests +
#      every PKGBUILD) -> out/*.pkg.tar.zst. Skipped with --packages DIR
#      (e.g. the unzipped `bass-packages` artifact from GitHub Actions; its
#      bass-packages.tar is unpacked automatically).
#   2. ISO: scripts/ci-iso-job.sh in a PRIVILEGED archlinux container
#      (mkarchiso needs chroot and mounts).
# Runs as root (re-runs itself with sudo). Works on a copy of the git-tracked
# files, so the containers never change owners in your checkout. Needs about
# 50 GB free in /var/tmp (override: BASS_BUILD_DIR=/path) and 1-2 hours.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pkgdir=""
while (($#)); do
  case "$1" in
    --packages)
      pkgdir="$(cd "${2:?--packages needs a directory}" && pwd)"
      shift
      ;;
    -h | --help)
      sed -n '2,13p' "$0"
      exit 0
      ;;
    *)
      echo "unknown option: $1 (try --help)" >&2
      exit 2
      ;;
  esac
  shift
done

if ((EUID != 0)); then
  args=()
  [[ -n "$pkgdir" ]] && args=(--packages "$pkgdir")
  exec sudo BASS_BUILD_DIR="${BASS_BUILD_DIR:-}" "$0" "${args[@]}"
fi
command -v podman >/dev/null 2>&1 || { echo "podman is not installed (sudo dnf install podman)" >&2; exit 1; }

base="${BASS_BUILD_DIR:-/var/tmp}"
build="$(mktemp -d "$base/bass-build.XXXXXX")"
trap 'rm -rf "$build/src" "$build/work"' EXIT
echo "build directory: $build"

# copy of the tracked files (what CI checks out)
mkdir -p "$build/src"
git -C "$repo" ls-files -z | (cd "$repo" && tar --null -T - -cf -) | tar -xf - -C "$build/src"

if [[ -z "$pkgdir" ]]; then
  echo "== building packages (scripts/ci-build-job.sh)"
  podman run --rm -v "$build/src:/work:Z" -w /work -e GITHUB_WORKSPACE=/work \
    docker.io/library/archlinux:latest scripts/ci-build-job.sh
  pkgdir="$build/src/out"
else
  mkdir -p "$build/src/out"
  cp -- "$pkgdir"/*.pkg.tar.zst "$build/src/out/"
  pkgdir="$build/src/out"
fi

echo "== building the ISO (scripts/ci-iso-job.sh)"
mkdir -p "$build/work" "$build/iso"
podman run --rm --privileged -v "$build/src:/work:Z" -v "$build/work:/build-work:Z" \
  -v "$build/iso:/build-out:Z" -w /work \
  docker.io/library/archlinux:latest scripts/ci-iso-job.sh /work/out /build-out /build-work/w

mkdir -p "$repo/out"
cp -- "$build/iso/bass-1.5-x86_64.iso" "$build/iso/bass-1.5-x86_64.iso.sha256" "$repo/out/"
if [[ -n "${SUDO_UID:-}" ]]; then
  chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$repo/out" "$repo/out/bass-1.5-x86_64.iso" "$repo/out/bass-1.5-x86_64.iso.sha256"
fi
rm -rf "$build"
trap - EXIT
echo "done: $repo/out/bass-1.5-x86_64.iso"
echo "write it to a USB stick (erases the stick!): sudo dd if=out/bass-1.5-x86_64.iso of=/dev/sdX bs=4M status=progress oflag=sync"
