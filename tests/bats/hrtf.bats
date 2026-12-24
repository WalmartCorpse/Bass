load helpers

setup() {
  setup_bass_env
  P="$BASS_REPO_DIR/packages/aur/bass-hrtf/PKGBUILD"
  export srcdir="$BASS_ROOT/src" pkgdir="$BASS_ROOT/pkg"
  DOC="$pkgdir/usr/share/licenses/bass-hrtf"
  SOFA="$pkgdir/usr/share/bass/hrtf/sadie-ii-ku100-48k.sofa"
}

# A stand-in for what makepkg leaves in $srcdir: the licence source and the
# unpacked archive, holding the given files.
fake_sources() {
  mkdir -p "$srcdir"
  echo "Apache License" >"$srcdir/SADIE-II-LICENSE-2.2.txt"
  : >"$srcdir/D1_HRIR_SOFA-2.2.zip"
  local f
  for f in "$@"; do
    mkdir -p "$srcdir/$(dirname "$f")"
    echo "$f" >"$srcdir/$f"
  done
}

# Run one PKGBUILD function the way makepkg does (errexit, inside $srcdir).
pkg_fn() {
  bash -ec 'source "$1"; cd "$srcdir"; "$2"' _ "$P" "$1"
}

@test "the head model package: SADIE II KU100 from Zenodo, checksummed, Apache-2.0, licence and attribution installed" {
  [ -f "$P" ]
  grep -qx 'pkgname=bass-hrtf' "$P"
  grep -qx 'pkgver=2.2' "$P"
  grep -qx "arch=('any')" "$P"
  grep -qx "license=('Apache-2.0')" "$P"
  grep -qF 'https://zenodo.org/records/12092466/files/D1_HRIR_SOFA.zip?download=1' "$P"
  grep -qF 'https://zenodo.org/records/12092466/files/LICENSE.txt?download=1' "$P"
  grep -qF "md5sums=('4850c1eb8e63e2d4f605edcdb4d5c883'" "$P"
  grep -qF "'0ba5044c64ef53cb0189c9546081e228')" "$P"
  ! grep -q 'SKIP' "$P" || false
  # sha256sums pinned from the first CI build's log, beside the md5sums.
  grep -qF "sha256sums=('366321fa78f211bacc0ec6bea96701625b196a5db54ec16748b0eab0b9705f75'" "$P"
  grep -qF "'49bbe9114e49214df2ccc324cb3ac8d1d1aa1c3a0947f94c286765e86647b32e')" "$P"
  ! grep -Ei '^install=|systemd|autostart|\.service|\.timer|\.socket' "$P" || false
}

@test "the head model package installs the one 48 kHz SOFA, the licence and the attribution" {
  fake_sources D1_HRIR_SOFA/D1_44K_16bit_256tap_FIR_SOFA.sofa \
    D1_HRIR_SOFA/D1_48K_24bit_256tap_FIR_SOFA.sofa \
    D1_HRIR_SOFA/D1_96K_24bit_512tap_FIR_SOFA.sofa \
    __MACOSX/D1_HRIR_SOFA/._D1_48K_24bit_256tap_FIR_SOFA.sofa
  run pkg_fn package
  [ "$status" -eq 0 ]
  [ "$(cat "$SOFA")" = D1_HRIR_SOFA/D1_48K_24bit_256tap_FIR_SOFA.sofa ]
  [ "$(stat -c %a "$SOFA")" = 644 ]
  [ "$(cat "$DOC/LICENSE")" = "Apache License" ]
  grep -qF 'https://doi.org/10.5281/zenodo.12092466' "$DOC/ATTRIBUTION"
  grep -qF 'Apache License, Version 2.0' "$DOC/ATTRIBUTION"
  [ ! -e "$DOC/NOTICE" ]
}

@test "the head model package ships a NOTICE file when the archive has one" {
  fake_sources a/D1_48K.sofa a/NOTICE.txt
  run pkg_fn package
  [ "$status" -eq 0 ]
  [ "$(cat "$DOC/NOTICE")" = a/NOTICE.txt ]
}

@test "the head model package fails the build with no 48 kHz SOFA, or with two" {
  fake_sources a/D1_44K.sofa
  run pkg_fn package
  [ "$status" -ne 0 ]
  [[ "$output" == *"found 0"* ]]
  [ ! -e "$SOFA" ]
  fake_sources a/D1_48K.sofa b/D1_48K.sofa
  run pkg_fn package
  [ "$status" -ne 0 ]
  [[ "$output" == *"found 2"* ]]
  [ ! -e "$SOFA" ]
}

@test "the head model package prints the sha256 of its sources to the build log" {
  fake_sources a/D1_48K.sofa
  run pkg_fn build
  [ "$status" -eq 0 ]
  local f
  for f in D1_HRIR_SOFA-2.2.zip SADIE-II-LICENSE-2.2.txt; do
    [[ "$output" == *"$(cd "$srcdir" && sha256sum "$f")"* ]]
  done
  [[ "$output" == *a/D1_48K.sofa* ]]
}
