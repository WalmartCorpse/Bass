load helpers

setup() {
  setup_bass_env
  CHECK="$BASS_REPO_DIR/scripts/check-meta.sh"
  META="$BASS_REPO_DIR/packages/bass-meta/PKGBUILD"
}

@test "meta has required deps" {
  run "$CHECK" "$META"
  [ "$status" -eq 0 ]
}

@test "meta reports missing required deps" {
  sed 's/ *'"'"'restic'"'"'//' "$META" > "$BASS_ROOT/PKGBUILD"
  run "$CHECK" "$BASS_ROOT/PKGBUILD"
  [ "$status" -eq 1 ]
  [[ "$output" == *restic* ]]
}

@test "meta never pulls banned packages" {
  for bad in sober overwolf yabridge nvidia-dkms nvidia-open-dkms; do
    sed "s/'restic'/'restic' '$bad'/" "$META" > "$BASS_ROOT/PKGBUILD"
    run "$CHECK" "$BASS_ROOT/PKGBUILD"
    [ "$status" -eq 1 ]
    [[ "$output" == *"$bad"* ]]
  done
}
