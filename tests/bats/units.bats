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

# ---- enabled units and WantedBy= (Bass 1.4) --------------------------------

# What Bass 1.3 already enabled (presets, install scripts, the ISO's .wants
# links, and `bass fan on`'s coolercontrold). 1.4 adds one timer to it.
ENABLED_BEFORE_14=(
  apparmor.service bass-backup.timer bass-boost-reset.service bass-boost-restore.service
  bass-boot-begin.service bass-boot-ok.timer bass-boot-reached.service bass-boot-session-ok.service
  bass-clean-reminder.timer bass-steam-compat.service bass-update-reminder.timer bluetooth.service
  coolercontrold.service firewalld.service joycond.service
  limine-snapper-sync.service NetworkManager.service snapper-cleanup.timer nvidia-hibernate.service
  nvidia-resume.service nvidia-suspend-then-hibernate.service nvidia-suspend.service
  pacman-init.service systemd-resolved.service
)
# The units from before 1.4 that hang on another target than timers.target.
WANTED_BEFORE_14=(
  bass-boost-restore.service:graphical-session.target
  bass-boost-reset.service:multi-user.target
  bass-boot-session-ok.service:graphical-session.target
  bass-steam-compat.service:default.target
  bass-boot-begin.service:sysinit.target
  bass-boot-reached.service:graphical.target
  pacman-init.service:multi-user.target
)

# enabled_units <repo>: every unit name the repo enables, one per line.
enabled_units() {
  {
    find "$1/packages" \( -name src -o -name pkg \) -prune -o -type f -name '*.preset' -exec sed -n 's/^enable //p' {} + 
    find "$1/packages" "$1/iso/airootfs" "$1/scripts" \( -name src -o -name pkg \) -prune -o -type f -print0 |
      xargs -0 grep -IhE '^[^#]*systemctl[^|;&]* (enable|preset) ' 2>/dev/null |
      sed -E 's/.*systemctl[^|;&]* (enable|preset) //; s/[>|;&].*//'
    find "$1/iso/airootfs" -path '*.wants/*' -printf '%f\n'
  } | tr ' ' '\n' | grep -E '\.(service|timer|socket|path|target|mount)$' | LC_ALL=C sort -u
}

# new_enabled <repo>: enabled units that 1.3 did not enable.
new_enabled() {
  LC_ALL=C comm -23 <(enabled_units "$1") <(printf '%s\n' "${ENABLED_BEFORE_14[@]}" | LC_ALL=C sort -u)
}

# odd_wantedby <dir>...: "<unit>:<target>" for every WantedBy= that is neither
# timers.target nor a known one from before 1.4.
odd_wantedby() {
  local f t u
  while IFS= read -r f; do
    u="${f##*/}"
    for t in $(sed -n 's/^WantedBy=//p' "$f"); do
      [ "$t" = timers.target ] && continue
      [[ " ${WANTED_BEFORE_14[*]} " == *" $u:$t "* ]] || echo "$u:$t"
    done
  done < <(find "$@" \( -name src -o -name pkg \) -prune -o -type f \
    \( -name '*.service' -o -name '*.timer' -o -name '*.socket' -o -name '*.path' -o -name '*.slice' \) -print)
}

@test "the only newly enabled units are bass-net-measure.timer and bass-disk-check.timer" {
  local new
  [ "$(enabled_units "$BASS_REPO_DIR" | wc -l)" -ge 15 ]
  new="$(new_enabled "$BASS_REPO_DIR")"
  [ "$new" = "$(printf '%s\n' bass-disk-check.timer bass-net-measure.timer)" ] || { echo "newly enabled: $new" >&2; return 1; }
}

@test "no new unit file has WantedBy= other than timers.target" {
  local odd
  odd="$(odd_wantedby "$BASS_REPO_DIR/packages" "$BASS_REPO_DIR/iso/airootfs")"
  [ -z "$odd" ] || { echo "$odd" >&2; return 1; }
}

@test "the enabled and WantedBy checks find planted units" {
  local d="$BASS_ROOT/repo"
  mkdir -p "$d/packages/x" "$d/iso/airootfs/etc/systemd/system/multi-user.target.wants" "$d/scripts"
  printf 'enable planted-a.service\n' >"$d/packages/x/90-x.preset"
  printf 'post_install() {\n  systemctl --global preset planted-b.timer >/dev/null 2>&1 || true\n}\n' >"$d/packages/x/x.install"
  printf 'systemctl enable --now planted-c.service || exit 1\n# systemctl enable ignored.service\n' >"$d/scripts/s.sh"
  : >"$d/iso/airootfs/etc/systemd/system/multi-user.target.wants/planted-d.service"
  printf '[Install]\nWantedBy=default.target\n' >"$d/packages/x/planted-e.service"
  printf '[Install]\nWantedBy=timers.target\n' >"$d/packages/x/planted-f.timer"
  run new_enabled "$d"
  [ "$output" = "$(printf 'planted-%s\n' a.service b.timer c.service d.service)" ]
  run odd_wantedby "$d/packages" "$d/iso/airootfs"
  [ "$output" = planted-e.service:default.target ]
}
