load helpers

setup() {
  setup_bass_env
  S="$BASS_REPO_DIR/scripts/ci-portable-flags.sh"
  D="$BASS_ROOT/etc"
  mkdir -p "$D/makepkg.conf.d"
  # CachyOS's pacman ships these: tuned for the machine that builds
  printf 'CFLAGS="-march=native -O3 -pipe"\nCXXFLAGS="$CFLAGS -Wp,-D_GLIBCXX_ASSERTIONS"\n' >"$D/makepkg.conf"
  printf 'RUSTFLAGS="-C opt-level=3 -C target-cpu=native"\n' >"$D/makepkg.conf.d/rust.conf"
}
teardown() { teardown_bass_env; }

@test "CI builds for x86-64-v3, never for the build server's own CPU" {
  run "$S" "$D/makepkg.conf"
  [ "$status" -eq 0 ]
  f="$D/makepkg.conf.d/zz-bass-portable.conf"
  [ -f "$f" ]
  out="$(bash -c 'source "$1"; for c in "$1".d/*.conf; do source "$c"; done; printf "%s\n%s\n%s\n" "$CFLAGS" "$CXXFLAGS" "$RUSTFLAGS"' _ "$D/makepkg.conf")"
  [[ "$out" != *native* ]]
  [[ "$out" == *"-march=x86-64-v3"* ]]
  [[ "$out" == *"target-cpu=x86-64-v3"* ]]
  [[ "$(sed -n 2p <<<"$out")" == *"-march=x86-64-v3"* ]]
}

@test "the check fails if anything still says native" {
  "$S" "$D/makepkg.conf"
  printf 'LDFLAGS="-Wl,-O1"\nCXXFLAGS="-march=native"\n' >"$D/makepkg.conf.d/zzz-late.conf"
  run "$S" "$D/makepkg.conf"
  [ "$status" -eq 1 ]
  [[ "$output" == *native* ]]
}

@test "ci-build.sh sets portable flags before building anything" {
  b="$BASS_REPO_DIR/scripts/ci-build.sh"
  p="$(grep -n 'ci-portable-flags.sh' "$b" | head -1 | cut -d: -f1)"
  m="$(grep -n 'makepkg \${flags' "$b" | head -1 | cut -d: -f1)"
  [ -n "$p" ] && [ -n "$m" ] && [ "$p" -lt "$m" ]
}
