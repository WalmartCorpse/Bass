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

# TODO(Task 14): bass-controlcenter and bass-welcome move back to depends once
# their packages exist; until then they are optdepends so bass-meta installs.
@test "meta lists the Task 14 GUIs as optdepends until they exist" {
  grep -qE "^  'bass-controlcenter: " "$META"
  grep -qE "^  'bass-welcome: " "$META"
  deps=$(sed 's/#.*$//' "$META" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" != *bass-controlcenter* ]]
  [[ "$deps" != *bass-welcome* ]]
  grep -q 'TODO(Task 14)' "$META"
}

@test "curseforge-bin is optional until upstream checksums are fixed" {
  grep -qE "^  'curseforge-bin: " "$META"
  deps=$(sed 's/#.*$//' "$META" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" != *curseforge-bin* ]]
}
