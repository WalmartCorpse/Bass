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

@test "meta depends on the Control Center and Welcome app" {
  deps=$(sed 's/#.*$//' "$META" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" == *"'bass-controlcenter'"* ]]
  [[ "$deps" == *"'bass-welcome'"* ]]
  ! grep -q 'TODO(Task 14)' "$META"
}

@test "CurseForge is not packaged (unpinnable upstream download); the AppImage is documented" {
  [ ! -e "$BASS_REPO_DIR/packages/aur/curseforge-bin" ]
  ! grep -q 'curseforge' "$META" || false
  ! grep -q '^allow_fail=(.*curseforge' "$BASS_REPO_DIR/scripts/ci-build.sh" || false
  grep -q 'AppImage' "$BASS_REPO_DIR/docs/INSTALL.md"
}

@test "1.1 apps are in bass-meta and the required list" {
  for p in obs-studio wallpaper-engine-kde-plugin-captsilver coolercontrol coolercontrold it87-dkms-git lsfg-vk \
    dkms linux-cachyos-headers lm_sensors cameractrls; do
    grep -q "'$p'" "$META" || { echo "missing in meta: $p" >&2; return 1; }
    grep -qw -- "$p" "$BASS_REPO_DIR/scripts/check-meta.sh" || { echo "missing in check-meta: $p" >&2; return 1; }
  done
}

@test "meta ships a file manager and archiver (Dolphin is pinned in the panel layout)" {
  deps=$(sed 's/#.*$//' "$META" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" == *"'dolphin'"* ]]
  [[ "$deps" == *"'ark'"* ]]
  sed "s/ *'dolphin'//" "$META" > "$BASS_ROOT/PKGBUILD"
  run "$CHECK" "$BASS_ROOT/PKGBUILD"
  [ "$status" -eq 1 ]
  [[ "$output" == *dolphin* ]]
}

@test "limine-snapper-sync and protonup-qt come from the CachyOS repos, not AUR mirrors" {
  [ ! -e "$BASS_REPO_DIR/packages/aur/limine-snapper-sync" ]
  [ ! -e "$BASS_REPO_DIR/packages/aur/protonup-qt" ]
  deps=$(sed 's/#.*$//' "$META" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" == *"'limine-snapper-sync'"* ]]
  [[ "$deps" == *"'protonup-qt'"* ]]
  grep -q 'limine-snapper-sync' "$CHECK"
}

@test "no package keeps files in src/ or pkg/ (makepkg deletes those before package())" {
  local d bad=""
  for d in "$BASS_REPO_DIR"/packages/bass-* "$BASS_REPO_DIR"/packages/aur/*; do
    [ -e "$d/src" ] && bad="$bad $d/src"
    [ -e "$d/pkg" ] && bad="$bad $d/pkg"
  done
  [ -z "$bad" ] || { echo "makepkg wipes these:$bad" >&2; return 1; }
  ! grep -n '\$startdir/src\|"\$src/src/' "$BASS_REPO_DIR"/packages/bass-*/PKGBUILD
}

@test "bass-meta depends on alsa-utils" {
  deps=$(sed 's/#.*$//' "$META" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" == *"'alsa-utils'"* ]]
}

@test "bass-meta depends on scx-scheds (the gaming scheduler scx_lavd, 1.4)" {
  deps=$(sed 's/#.*$//' "$META" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" == *"'scx-scheds'"* ]]
}

@test "1.4: bass-meta pulls the CaptSilver wallpaper plugin, not the old RainyPixel one" {
  ! grep -q 'wallpaper-engine-kde-plugin-git' "$META" || false
  ! grep -qw 'wallpaper-engine-kde-plugin-git' "$BASS_REPO_DIR/scripts/check-meta.sh" || false
  sed "s/ *'wallpaper-engine-kde-plugin-captsilver'//" "$META" >"$BASS_ROOT/PKGBUILD"
  run "$CHECK" "$BASS_ROOT/PKGBUILD"
  [ "$status" -eq 1 ]
  [[ "$output" == *wallpaper-engine-kde-plugin-captsilver* ]]
}

@test "bass-meta ships Spotify (spotify-launcher, from the official Arch repo)" {
  deps=$(sed 's/#.*$//' "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" == *"'spotify-launcher'"* ]]
  grep -q 'spotify-launcher' "$BASS_REPO_DIR/scripts/check-meta.sh"
}

@test "bass-meta pulls in bass-hrtf and check-meta requires it" {
  deps=$(sed 's/#.*$//' "$META" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" == *"'bass-hrtf'"* ]]
  sed "s/ *'bass-hrtf'//" "$META" >"$BASS_ROOT/PKGBUILD"
  run "$CHECK" "$BASS_ROOT/PKGBUILD"
  [ "$status" -eq 1 ]
  [[ "$output" == *"missing required dependency: bass-hrtf"* ]]
}
