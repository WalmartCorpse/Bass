#!/usr/bin/env bash
# ci-portable-flags.sh [makepkg.conf]
# Packages built in CI must run on any x86-64-v3 CPU (the owner's Ryzen 7
# 5700X), not only on the build server's. CachyOS's pacman package ships a
# makepkg.conf with CFLAGS -march=native and a makepkg.conf.d/rust.conf with
# RUSTFLAGS target-cpu=native: built on a GitHub runner with AVX-512, the
# GoXLR Utility died with SIGILL (illegal instruction) on the 5700X.
# Writes makepkg.conf.d/zz-bass-portable.conf (sourced last), then checks the
# effective flags; exit 1 if any still say "native".
set -euo pipefail

conf="${1:-/etc/makepkg.conf}"
dir="$conf.d"
mkdir -p "$dir"
cat >"$dir/zz-bass-portable.conf" <<'CONF'
# Bass CI (scripts/ci-portable-flags.sh): build for x86-64-v3, never -march=native.
CFLAGS="-march=x86-64-v3 -mtune=generic -O2 -pipe -fno-plt -fexceptions -Wp,-D_FORTIFY_SOURCE=3 -Wformat -Werror=format-security -fstack-clash-protection -fcf-protection -fno-omit-frame-pointer -mno-omit-leaf-frame-pointer"
CXXFLAGS="$CFLAGS -Wp,-D_GLIBCXX_ASSERTIONS"
RUSTFLAGS="-C opt-level=3 -C target-cpu=x86-64-v3"
CONF

# What makepkg will use: makepkg.conf, then makepkg.conf.d/*.conf in order.
flags="$(bash -c 'source "$1"; for c in "$1".d/*.conf; do [ -f "$c" ] && source "$c"; done
  printf "CFLAGS=%s\nCXXFLAGS=%s\nRUSTFLAGS=%s\nLDFLAGS=%s\n" "${CFLAGS:-}" "${CXXFLAGS:-}" "${RUSTFLAGS:-}" "${LDFLAGS:-}"' _ "$conf")"
echo "$flags"
if grep -q native <<<"$flags"; then
  echo "ci-portable-flags: build flags still target the build machine (native); packages would crash on other CPUs" >&2
  exit 1
fi
