load helpers

setup() {
  setup_bass_env
  SCRIPT="$BASS_REPO_DIR/scripts/ci-check-repos.sh"
  FB="$BASS_ROOT/fakebin"
  mkdir -p "$FB" "$BASS_ROOT/work/packages/bass-meta"
  cat >"$FB/makepkg" <<'X'
#!/usr/bin/env bash
printf 'pkgbase = bass-meta\n\tdepends = linux-cachyos\n\tdepends = linux-cachyos-nvidia-open\npkgname = bass-meta\n'
X
  cat >"$FB/pacman" <<'X'
#!/usr/bin/env bash
# pacman -Si <pkg>
case "$2" in
  linux-cachyos) printf 'Version         : 6.12.1-1\nDepends On      : coreutils\n' ;;
  linux-cachyos-nvidia-open) printf 'Version         : 6.12.1-2\nDepends On      : %s\n' "$NVIDIA_DEPENDS" ;;
  *) exit 1 ;;
esac
X
  chmod +x "$FB/makepkg" "$FB/pacman"
  touch "$BASS_ROOT/work/packages/bass-meta/PKGBUILD"
}
teardown() { teardown_bass_env; }

run_check() { PATH="$FB:$PATH" run bash -c "cd \"$BASS_ROOT/work\" && bash \"$SCRIPT\""; }

@test "ci check passes when the nvidia module depends on linux-cachyos=version" {
  export NVIDIA_DEPENDS='linux-cachyos=6.12.1-1 nvidia-utils'
  run_check
  [ "$status" -eq 0 ]
}

@test "ci check fails when the nvidia module has no versioned linux-cachyos dependency" {
  export NVIDIA_DEPENDS='linux-cachyos nvidia-utils'
  run_check
  [ "$status" -eq 1 ]
  [[ "$output" == *"does not depend on linux-cachyos="* ]]
}
