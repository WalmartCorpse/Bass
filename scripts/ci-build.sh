#!/usr/bin/env bash
# ci-build.sh <outdir>
# Build every package dir that exists (packages/aur/* and packages/bass-*) with
# makepkg as the non-root user "builder", into <outdir>. Runs as root inside the
# archlinux container. Never signs. Each finished package is added to a local
# repo so later packages can depend on earlier ones; failed packages are retried
# after the others (dependency order).
set -euo pipefail

out=${1:?usage: ci-build.sh <outdir>}
src=$(pwd)
mkdir -p "$out"
out=$(cd "$out" && pwd)
chown builder: "$out"
df -h /

# Build for x86-64-v3, not for this runner's CPU (CachyOS's makepkg.conf says
# -march=native / target-cpu=native); fails if anything still says native.
"$src/scripts/ci-portable-flags.sh" /etc/makepkg.conf

# Builds are always unsigned: build code (including mirrored AUR PKGBUILDs) must
# never run with the signing key present. scripts/ci-sign.sh signs afterwards.

# Let builder write only to its own build copy and the output dir.
work=$(mktemp -d)
chown builder: "$work"

# Free disk between packages: build tree (src/ pkg/), package copy, pacman cache,
# and the build user's tool caches (cargo, npm, pnpm, go, ...).
cleanup_after_build() {
  rm -rf "${work:?}/$1" "${work:?}/dest-$1"
  pacman -Scc --noconfirm >/dev/null
  rm -rf /home/builder/.cache /home/builder/.cargo/registry /home/builder/.cargo/git \
    /home/builder/.npm /home/builder/.local/share/pnpm /home/builder/go /home/builder/.gradle
  echo "disk after $1:"
  df -h /
}

# Packages whose failure is only a warning (upstream checksum churn, etc.).
# Empty: curseforge-bin (unversioned upstream download, stale checksum) was
# dropped in 1.1; CurseForge's own AppImage is documented instead.
allow_fail=()

local_repo_ready=0
shopt -s nullglob
pending=()
for d in "$src"/packages/aur/*/ "$src"/packages/bass-*/; do
  d=${d%/}
  [ -f "$d/PKGBUILD" ] && pending+=("$d")
done

# Packages from packages/aur that an earlier run built (prebuilt/<name>/, the
# workflow's cache; its key changes with their files, this script and the
# week). Used as they are; new ones are put there for the next run. Bass's own
# packages are always built.
prebuilt="$src/prebuilt"
mkdir -p "$prebuilt"

# add_built <file>...: put packages in the output and the local repo.
add_built() {
  cp -a "$@" "$out"/
  chown builder: "$out"/*.pkg.tar.zst
  su builder -c "repo-add '$out/bass-local.db.tar.zst' $(printf "'%s' " "$@")"
  if [ "$local_repo_ready" -eq 0 ]; then
    printf '\n[bass-local]\nSigLevel = Optional TrustAll\nServer = file://%s\n' "$out" >> /etc/pacman.conf
    local_repo_ready=1
  fi
  pacman -Sy --noconfirm
}

todo=()
for d in "${pending[@]}"; do
  name=$(basename "$d")
  have=("$prebuilt/$name"/*.pkg.tar.zst)
  if [[ "$d" == "$src/packages/aur/"* ]] && [ ${#have[@]} -gt 0 ]; then
    echo "$name: built by an earlier run, used again"
    add_built "${have[@]}"
  else
    todo+=("$d")
  fi
done
pending=("${todo[@]}")

# Build order: some mirrored packages depend on others from this repo (for
# example goxlr-utility-ui needs goxlr-utility) and are not in any other repo.
# Build what we can, retry the failures after each pass, stop when a full pass
# makes no progress.
while [ ${#pending[@]} -gt 0 ]; do
  failed=()
  built_any=0
  for d in "${pending[@]}"; do
    name=$(basename "$d")
    echo "::group::build $name"
    rm -rf "${work:?}/$name" "${work:?}/dest-$name"
    cp -a "$d" "$work/$name"
    mkdir "$work/dest-$name"
    chown -R builder: "$work/$name" "$work/dest-$name"
    # bass-meta is a dependency list only: do not install its dependencies to
    # build an empty package (they may not exist yet).
    flags=(--syncdeps --rmdeps --noconfirm --needed --cleanbuild)
    [ "$name" = bass-meta ] && flags=(--nodeps --noconfirm --cleanbuild)
    if su builder -c "cd '$work/$name' && PKGDEST='$work/dest-$name' makepkg ${flags[*]}"; then
      echo "::endgroup::"
      built_any=1
      # only the package(s) just built
      add_built "$work/dest-$name"/*.pkg.tar.zst
      if [[ "$d" == "$src/packages/aur/"* ]]; then
        mkdir -p "$prebuilt/$name"
        cp "$work/dest-$name"/*.pkg.tar.zst "$prebuilt/$name"/
      fi
      cleanup_after_build "$name"
    else
      echo "::endgroup::"
      echo "build of $name failed; will retry after the other packages" >&2
      failed+=("$d")
    fi
  done
  if [ ${#failed[@]} -gt 0 ] && [ "$built_any" -eq 0 ]; then
    # No progress. Packages on the allow-to-fail list only produce a warning;
    # any other failure is fatal.
    fatal=()
    for d in "${failed[@]}"; do
      name=$(basename "$d")
      if [[ " ${allow_fail[*]} " == *" $name "* ]]; then
        echo "WARNING: $name could not be built and is on the allow-to-fail list; continuing without it" >&2
        echo "::warning::$name could not be built (allowed to fail)"
      else
        fatal+=("$d")
      fi
    done
    if [ ${#fatal[@]} -gt 0 ]; then
      echo "no progress; these packages could not be built:" >&2
      printf '  %s\n' "${fatal[@]}" >&2
      exit 1
    fi
    break
  fi
  pending=("${failed[@]}")
done

# Drop the helper local repo db from the output; the real db is made by ci-sign.sh.
rm -f "$out"/bass-local.db* "$out"/bass-local.files*
ls -l "$out"
