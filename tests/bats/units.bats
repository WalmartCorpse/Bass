load helpers

# Unit policy (Bass 1.4 Global Constraints). One shared list of names that
# Bass never ships or enables; later tasks add their names here (Task 13:
# ratbagd, maccel) instead of writing the same grep again. Task 17 adds the
# "only enabled unit" and WantedBy= checks to this file.
NEVER_SHIPPED=(
  ananicy-cpp # CachyOS wiki: can hang with sched_ext; nothing always-on (1.4 item 9)
  scx_loader  # resident D-Bus scheduler manager; Bass runs a transient scx_lavd per game (1.4 item 1)
  ratbagd     # libratbag's daemon: D-Bus activated, only while Piper is open (bass mouse piper, 1.4 item 16)
  maccel      # mouse-curve kernel module: an owner decision, not shipped (1.4 item 16)
)

setup() {
  setup_bass_env
}
teardown() {
  teardown_bass_env
}

# never_hits <file>...: print "<file>: <name>" for every listed name found in
# the files outside comments (a package list, a manifest line, a preset or an
# install script's enable), and every file whose path holds a name.
never_hits() {
  local f n
  for f in "$@"; do
    for n in "${NEVER_SHIPPED[@]}"; do
      [[ "$f" == *"$n"* ]] && echo "$f: $n (file name)"
      [ -f "$f" ] || continue
      sed 's/#.*$//' "$f" | grep -qwF -- "$n" && echo "$f: $n"
    done
  done
  return 0
}

# _shipping_files: every PKGBUILD, files.manifest, systemd preset and pacman
# .install script of the repo's packages, the ISO package list, and every
# file of the ISO's root file system (enable symlinks included).
_shipping_files() {
  find "$BASS_REPO_DIR/packages" \( -name src -o -name pkg \) -prune -o -type f \
    \( -name PKGBUILD -o -name files.manifest -o -name '*.preset' -o -name '*.install' \) -print
  echo "$BASS_REPO_DIR/iso/packages.x86_64"
  find "$BASS_REPO_DIR/iso/airootfs" \( -type f -o -type l \) -print
}

@test "nothing ships or enables a never-shipped name (ananicy-cpp, scx_loader, ratbagd, maccel)" {
  local hits
  mapfile -t files < <(_shipping_files)
  [ "${#files[@]}" -gt 10 ]
  hits="$(never_hits "${files[@]}")"
  [ -z "$hits" ] || { echo "$hits" >&2; return 1; }
}

@test "the never-shipped check finds a planted name and ignores comments" {
  local d="$BASS_ROOT/pkg"
  mkdir -p "$d"
  printf "depends=('restic' 'ananicy-cpp')\n" >"$d/PKGBUILD"
  printf 'enable scx_loader.service\n' >"$d/80-x.preset"
  printf '# scx_loader stays off; ananicy-cpp is never shipped\n' >"$d/files.manifest"
  : >"$d/ananicy-cpp.service"
  run never_hits "$d/PKGBUILD" "$d/80-x.preset" "$d/files.manifest" "$d/ananicy-cpp.service"
  [[ "$output" == *"PKGBUILD: ananicy-cpp"* ]]
  [[ "$output" == *"80-x.preset: scx_loader"* ]]
  [[ "$output" == *"ananicy-cpp.service: ananicy-cpp (file name)"* ]]
  [[ "$output" != *"files.manifest"* ]]
}
