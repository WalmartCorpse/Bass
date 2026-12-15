load helpers
bats_require_minimum_version 1.5.0

# Calamares post-install scripts (iso/airootfs/etc/calamares/bass/*). They run
# inside the installed system (chroot); here BASS_ROOT stands in for its / and
# every system command is a logging fake.

setup() {
  setup_bass_env
  SCRIPTS="$BASS_REPO_DIR/iso/airootfs/etc/calamares/bass"
  FX="$BASS_ROOT/fx"
  mkdir -p "$FX"
  export BASS_STUB_FIXTURES="$FX"
  echo btrfs >"$FX/findmnt"
  FAKEBIN="$(mktemp -d)"
  export PATH="$FAKEBIN:$PATH"
  for c in pacman pacman-key flatpak curl limine-update mkinitcpio; do fake "$c"; done
  # btrfs subvolume create makes the directory, like the real one
  cat >"$FAKEBIN/btrfs" <<'EOF'
#!/usr/bin/env bash
printf 'btrfs %s\n' "$*" >>"$BASS_TEST_LOG"
[ "$1 $2" = "subvolume create" ] && mkdir -p "$3"
exit 0
EOF
  chmod +x "$FAKEBIN/btrfs"
  R="$BASS_ROOT"
}
teardown() {
  rm -rf "$FAKEBIN"
  teardown_bass_env
}

# fake <name> [rc]: logging command that exits rc (default 0).
fake() {
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s $*" >>"$BASS_TEST_LOG"\nexit %s\n' "$1" "${2:-0}" >"$FAKEBIN/$1"
  chmod +x "$FAKEBIN/$1"
}

live_tree() {
  mkdir -p "$R/etc/sudoers.d" "$R/etc/polkit-1/rules.d" "$R/etc/sddm.conf.d" \
    "$R/etc/systemd/system/multi-user.target.wants" "$R/etc/systemd/journald.conf.d" \
    "$R/etc/systemd/logind.conf.d" "$R/etc/mkinitcpio.conf.d" "$R/etc/mkinitcpio.d" \
    "$R/usr/local/bin" "$R/usr/local/share/applications" "$R/usr/local/share/bass-live" \
    "$R/usr/lib/modules/6.18.1-2-cachyos" "$R/usr/share/mkinitcpio"
  echo '%wheel ALL=(ALL) NOPASSWD: ALL' >"$R/etc/sudoers.d/00-bass-live"
  echo 'keep me' >"$R/etc/sudoers.d/10-installer"
  echo 'rule' >"$R/etc/polkit-1/rules.d/48-bass-live.rules"
  printf '[Autologin]\nUser=liveuser\n' >"$R/etc/sddm.conf.d/00-bass-live.conf"
  touch "$R/etc/systemd/system/pacman-init.service" "$R/etc/systemd/system/etc-pacman.d-gnupg.mount"
  ln -s ../pacman-init.service "$R/etc/systemd/system/multi-user.target.wants/pacman-init.service"
  touch "$R/etc/systemd/journald.conf.d/zz-bass-live-volatile.conf" \
    "$R/etc/systemd/logind.conf.d/00-bass-live-nosuspend.conf" \
    "$R/usr/local/bin/bass-install" "$R/usr/local/share/applications/bass-install.desktop"
  echo 'HOOKS=(base udev archiso)' >"$R/etc/mkinitcpio.conf.d/archiso.conf"
  printf "PRESETS=('archiso')\narchiso_config='/etc/mkinitcpio.conf.d/archiso.conf'\n" >"$R/etc/mkinitcpio.d/linux-cachyos.preset"
  echo linux-cachyos >"$R/usr/lib/modules/6.18.1-2-cachyos/pkgbase"
  printf "ALL_kver=\"/boot/vmlinuz-%%PKGBASE%%\"\nPRESETS=('default' 'fallback')\n" >"$R/usr/share/mkinitcpio/hook.preset"
}

installed_tree() {
  mkdir -p "$R/etc/default" "$R/etc/conf.d" "$R/boot" "$R/usr/lib/systemd/system-preset" \
    "$R/usr/lib/systemd/user-preset" "$R/usr/lib/bass" "$R/etc/calamares/bass" "$R/opt/bass-offline" \
    "$R/usr/lib/initcpio/install" "$R/etc/mkinitcpio.conf.d" "$R/etc/snapper/configs"
  printf 'ESP_PATH="/boot"\nKERNEL_CMDLINE[default]+="quiet nowatchdog splash rw rootflags=subvol=/@ root=UUID=1234"\n' >"$R/etc/default/limine"
  printf 'timeout: 5\n/+CachyOS\n# CachyOS Limine theme\n' >"$R/boot/limine.conf"
  printf 'TARGET_OS_NAME="Arch Linux"\nMAX_SNAPSHOT_ENTRIES=8\n' >"$R/etc/limine-snapper-sync.conf"
  printf '# snapper\nSNAPPER_CONFIGS=""\n' >"$R/etc/conf.d/snapper"
  echo 'SUBVOLUME="/"' >"$R/etc/snapper/configs/root"
  printf 'enable bass-boost-reset.service\n' >"$R/usr/lib/systemd/system-preset/80-bass.preset"
  printf 'enable apparmor.service\nenable firewalld.service\n' >"$R/usr/lib/systemd/system-preset/81-bass-settings.preset"
  printf 'enable bass-update-reminder.timer\n' >"$R/usr/lib/systemd/user-preset/81-bass-settings.preset"
  printf 'enable *\n' >"$R/usr/lib/systemd/system-preset/90-systemd.preset"
  printf '#!/usr/bin/env bash\nprintf "bass-root %%s\\n" "$*" >>"$BASS_TEST_LOG"\n' >"$R/usr/lib/bass/bass-root"
  chmod +x "$R/usr/lib/bass/bass-root"
  touch "$R/opt/bass-offline/limine-mkinitcpio-hook-1.0-1-any.pkg.tar.zst"
  touch "$R/usr/lib/initcpio/install/sd-btrfs-overlayfs" "$R/usr/lib/initcpio/install/btrfs-overlayfs"
  # what CachyOS's initcpiocfg writes for Btrfs with useSystemdHook: true
  echo 'HOOKS=(base systemd autodetect microcode modconf block keyboard sd-vconsole plymouth filesystems)' >"$R/etc/mkinitcpio.conf"
  echo 'x' >"$R/etc/calamares/bass/bass-post"
}

# --- bass-prepare -----------------------------------------------------------

@test "prepare removes the live passwordless sudo, polkit and autologin" {
  live_tree
  run "$SCRIPTS/bass-prepare"
  [ "$status" -eq 0 ]
  [ ! -e "$R/etc/sudoers.d/00-bass-live" ]
  [ ! -e "$R/etc/polkit-1/rules.d/48-bass-live.rules" ]
  [ ! -e "$R/etc/sddm.conf.d/00-bass-live.conf" ]
  [ -f "$R/etc/sudoers.d/10-installer" ]
}

@test "prepare removes live-only units, journald/logind tweaks and the installer launcher" {
  live_tree
  run "$SCRIPTS/bass-prepare"
  [ "$status" -eq 0 ]
  for f in etc/systemd/system/pacman-init.service etc/systemd/system/etc-pacman.d-gnupg.mount \
    etc/systemd/system/multi-user.target.wants/pacman-init.service \
    etc/systemd/journald.conf.d/zz-bass-live-volatile.conf etc/systemd/logind.conf.d/00-bass-live-nosuspend.conf \
    usr/local/bin/bass-install usr/local/share/applications/bass-install.desktop usr/local/share/bass-live; do
    [ ! -e "$R/$f" ] && [ ! -L "$R/$f" ] || { echo "still there: $f"; return 1; }
  done
}

@test "prepare drops the archiso initramfs config and restores the kernel preset" {
  live_tree
  run "$SCRIPTS/bass-prepare"
  [ "$status" -eq 0 ]
  [ ! -e "$R/etc/mkinitcpio.conf.d/archiso.conf" ]
  ! grep -q archiso "$R/etc/mkinitcpio.d/linux-cachyos.preset" || false
  grep -qx 'ALL_kver="/boot/vmlinuz-linux-cachyos"' "$R/etc/mkinitcpio.d/linux-cachyos.preset"
}

@test "prepare initialises a fresh pacman keyring" {
  live_tree
  run "$SCRIPTS/bass-prepare"
  [ "$status" -eq 0 ]
  assert_called "pacman-key --init"
  assert_called "pacman-key --populate archlinux cachyos"
}

# --- bass-post --------------------------------------------------------------

@test "bass-post syncs pacman databases when online" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  assert_called "pacman -Sy --noconfirm"
}

@test "bass-post skips the database sync when offline and still succeeds" {
  installed_tree
  fake curl 7
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  ! grep -q '^pacman -Sy' "$BASS_TEST_LOG" || false
}

@test "first update syncs databases when missing" {
  # The Control Center's Updates page runs paru -Syu: the -y refreshes the
  # sync databases a fresh install does not have yet.
  cmd="$(python3 -I -c "import ast,sys; t=ast.parse(open('$BASS_REPO_DIR/packages/bass-controlcenter/pysrc/bass_cc/pages/updates.py').read()); print([ast.literal_eval(n.value) for n in t.body if isinstance(n, ast.Assign) and n.targets[0].id=='UPDATE_CMD'][0][1])")"
  [[ "$cmd" == -S*y*u* ]]
}

@test "post removes live-only packages before snapshots are set up" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  assert_called "pacman -Rns --noconfirm bass-calamares"
  assert_called "pacman -Rns --noconfirm mkinitcpio-archiso"
  rm_line="$(grep -n '^pacman -Rns' "$BASS_TEST_LOG" | tail -1 | cut -d: -f1)"
  snap_line="$(grep -n '^btrfs subvolume create' "$BASS_TEST_LOG" | cut -d: -f1)"
  [ "$rm_line" -lt "$snap_line" ]
}

@test "post installs the offline Limine mkinitcpio hook package like CachyOS" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  assert_called "pacman -U --noconfirm --ask=4 $R/opt/bass-offline/limine-mkinitcpio-hook-1.0-1-any.pkg.tar.zst"
  [ ! -e "$R/opt/bass-offline" ]
}

@test "post adds sd-btrfs-overlayfs to a systemd-based initramfs" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  grep -qx 'HOOKS+=(sd-btrfs-overlayfs)' "$R/etc/mkinitcpio.conf.d/10-limine-snapper-sync.conf"
}

@test "post adds btrfs-overlayfs to a busybox (udev) initramfs" {
  installed_tree
  echo 'HOOKS=(base udev autodetect microcode modconf block keyboard keymap consolefont plymouth filesystems)' >"$R/etc/mkinitcpio.conf"
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  grep -qx 'HOOKS+=(btrfs-overlayfs)' "$R/etc/mkinitcpio.conf.d/10-limine-snapper-sync.conf"
  ! grep -q 'sd-btrfs-overlayfs' "$R/etc/mkinitcpio.conf.d/10-limine-snapper-sync.conf" || false
}

@test "post reads the last HOOKS assignment, drop-ins included" {
  installed_tree
  echo 'HOOKS=(base udev block filesystems)' >"$R/etc/mkinitcpio.conf"
  echo 'HOOKS=(base systemd block filesystems)' >"$R/etc/mkinitcpio.conf.d/50-local.conf"
  run "$SCRIPTS/bass-post"
  grep -qx 'HOOKS+=(sd-btrfs-overlayfs)' "$R/etc/mkinitcpio.conf.d/10-limine-snapper-sync.conf"
}

@test "post ignores comments in HOOKS lines" {
  installed_tree
  echo 'HOOKS=(base udev block filesystems) # was: base systemd ...' >"$R/etc/mkinitcpio.conf"
  run "$SCRIPTS/bass-post"
  grep -qx 'HOOKS+=(btrfs-overlayfs)' "$R/etc/mkinitcpio.conf.d/10-limine-snapper-sync.conf"
}

@test "post reads a HOOKS array that spans several lines" {
  installed_tree
  printf 'MODULES=()\nHOOKS=(base\n  systemd   # systemd-based\n  autodetect block filesystems\n)\nCOMPRESSION="zstd"\n' >"$R/etc/mkinitcpio.conf"
  run "$SCRIPTS/bass-post"
  grep -qx 'HOOKS+=(sd-btrfs-overlayfs)' "$R/etc/mkinitcpio.conf.d/10-limine-snapper-sync.conf"
}

@test "post rebuilds the initramfs after adding the overlay hook, before Limine" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  assert_called "mkinitcpio -P"
  mk="$(grep -n '^mkinitcpio -P' "$BASS_TEST_LOG" | cut -d: -f1)"
  lsm="$(grep -n '^bass-root kernel-lsm' "$BASS_TEST_LOG" | cut -d: -f1)"
  upd="$(grep -n '^limine-update' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)"
  snap="$(grep -n '^systemctl enable limine-snapper-sync' "$BASS_TEST_LOG" | cut -d: -f1)"
  [ "$mk" -lt "$lsm" ] && [ "$mk" -lt "$upd" ] && [ "$mk" -lt "$snap" ]
}

@test "post fails loudly when the initramfs rebuild fails" {
  installed_tree
  fake mkinitcpio 1
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 1 ]
  [[ "$output" == *"mkinitcpio -P failed"* ]]
}

@test "post warns and adds no overlay hook when the matching hook is not installed" {
  installed_tree
  rm "$R/usr/lib/initcpio/install/sd-btrfs-overlayfs"
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  [ ! -e "$R/etc/mkinitcpio.conf.d/10-limine-snapper-sync.conf" ]
  [[ "$output" == *"sd-btrfs-overlayfs"*"not installed"* ]]
}

@test "post runs its package changes with snap-pac skipped" {
  installed_tree
  cat >"$FAKEBIN/pacman" <<'EOF2'
#!/usr/bin/env bash
printf 'pacman %s SNAP_PAC_SKIP=%s\n' "$*" "${SNAP_PAC_SKIP:-}" >>"$BASS_TEST_LOG"
EOF2
  chmod +x "$FAKEBIN/pacman"
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  grep -q '^pacman -Rns --noconfirm bass-calamares SNAP_PAC_SKIP=y$' "$BASS_TEST_LOG"
  grep -q '^pacman -U .* SNAP_PAC_SKIP=y$' "$BASS_TEST_LOG"
}

@test "post sets up snapper: nested .snapshots subvolume and root config registered" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  assert_called "btrfs subvolume create $R/.snapshots"
  [ "$(stat -c %a "$R/.snapshots")" = 750 ]
  grep -qx 'SNAPPER_CONFIGS="root"' "$R/etc/conf.d/snapper"
  [ "$(grep -c '^SNAPPER_CONFIGS=' "$R/etc/conf.d/snapper")" -eq 1 ]
}

@test "post skips snapshots (with a warning) when / is not Btrfs" {
  installed_tree
  echo ext4 >"$FX/findmnt"
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  [[ "$output" == *"not Btrfs"* ]]
  ! grep -q '^btrfs subvolume create' "$BASS_TEST_LOG" || false
  ! grep -q '^snapper' "$BASS_TEST_LOG" || false
}

@test "post names the boot menu Bass and enables limine-snapper-sync" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  grep -qx 'TARGET_OS_NAME="Bass"' "$R/etc/limine-snapper-sync.conf"
  grep -qx '/+Bass' "$R/boot/limine.conf"
  ! grep -q CachyOS "$R/boot/limine.conf" || false
  assert_called "systemctl enable limine-snapper-sync.service snapper-cleanup.timer"
}

@test "post applies only Bass presets, never preset-all" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  assert_called "systemctl preset bass-boost-reset.service apparmor.service firewalld.service"
  assert_called "systemctl --global preset bass-update-reminder.timer"
  ! grep -q 'preset-all' "$BASS_TEST_LOG" || false
}

@test "post adds the LSM list via bass-root kernel-lsm, then refreshes Limine" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  assert_called "bass-root kernel-lsm"
  lsm="$(grep -n '^bass-root kernel-lsm' "$BASS_TEST_LOG" | cut -d: -f1)"
  upd="$(grep -n '^limine-update' "$BASS_TEST_LOG" | tail -1 | cut -d: -f1)"
  [ "$lsm" -lt "$upd" ]
}

@test "post keeps splash on the kernel command line" {
  installed_tree
  printf 'ESP_PATH="/boot"\nKERNEL_CMDLINE[default]+="quiet rw root=UUID=1234"\n' >"$R/etc/default/limine"
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  grep -qx 'KERNEL_CMDLINE\[default\]+=" splash"' "$R/etc/default/limine"
  # already there: not added twice
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$(grep -c splash "$R/etc/default/limine")" -eq 1 ]
}

@test "post never creates a lone KERNEL_CMDLINE (would drop root=)" {
  installed_tree
  printf 'ESP_PATH="/boot"\n' >"$R/etc/default/limine"
  run "$SCRIPTS/bass-post"
  ! grep -q KERNEL_CMDLINE "$R/etc/default/limine" || false
  [[ "$output" == *"WARNING"* ]]
}

@test "post takes the installation snapshot last and removes installer files" {
  installed_tree
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  assert_called "snapper --no-dbus -c root create --description Bass installed --userdata important=yes"
  [ "$(tail -1 "$BASS_TEST_LOG")" = "snapper --no-dbus -c root create --description Bass installed --userdata important=yes" ]
  [ ! -e "$R/etc/calamares" ]
}

@test "post fails when Limine cannot be refreshed" {
  installed_tree
  fake limine-update 1
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 1 ]
  [[ "$output" == *"limine-update"* ]]
}

@test "post installs Zen only as a fallback when the ISO lacks it and the network is up" {
  installed_tree
  run "$SCRIPTS/bass-post"
  # fake flatpak info succeeds: already installed, nothing downloaded
  ! grep -q '^flatpak install' "$BASS_TEST_LOG" || false
  fake flatpak 1
  cat >"$FAKEBIN/flatpak" <<'EOF'
#!/usr/bin/env bash
printf 'flatpak %s\n' "$*" >>"$BASS_TEST_LOG"
[ "$1" = info ] && exit 1
exit 0
EOF
  installed_tree
  run "$SCRIPTS/bass-post"
  assert_called "flatpak install -y --noninteractive --system flathub app.zen_browser.zen"
}

@test "installer scripts pass shellcheck" {
  shellcheck -x "$SCRIPTS/bass-prepare" "$SCRIPTS/bass-post"
}

# --- btrfs layout (Calamares + kpmcore 26.12 left fstab and rootflags out) ---

# fake_findmnt: the target as Calamares has it mounted (Bass layout on btrfs).
fake_findmnt() {
  cat >"$FAKEBIN/findmnt" <<'EOF2'
#!/usr/bin/env bash
printf 'findmnt %s\n' "$*" >>"$BASS_TEST_LOG"
U=42cffd84-9c09-4fae-a3ff-75549eb9a0a9
case "$*" in
  "-no FSTYPE /") echo btrfs ;;
  "-no UUID,FSROOT --mountpoint /") echo "$U /@" ;;
  "-no UUID,FSROOT --mountpoint /home") echo "$U /@home" ;;
  "-no UUID,FSROOT --mountpoint /var/log") echo "$U /@log" ;;
  "-no UUID,FSROOT --mountpoint /var/cache") echo "$U /@cache" ;;
  *) exit 1 ;;
esac
EOF2
  chmod +x "$FAKEBIN/findmnt"
}

@test "post writes the btrfs subvolumes into fstab and rootflags onto the kernel command line" {
  installed_tree
  fake_findmnt
  U=42cffd84-9c09-4fae-a3ff-75549eb9a0a9
  printf 'UUID=7AFB-2A01 /boot vfat defaults,umask=0077 0 2\nUUID=%s / btrfs defaults,noatime,compress=zstd:1 0 0\ntmpfs /tmp tmpfs defaults,noatime,mode=1777 0 0\n' "$U" >"$R/etc/fstab"
  printf 'ESP_PATH="/boot"\nKERNEL_CMDLINE[default]+="quiet nowatchdog splash rw root=UUID=%s"\n' "$U" >"$R/etc/default/limine"
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  grep -qx "UUID=$U / btrfs subvol=/@,defaults,noatime,compress=zstd:1 0 0" "$R/etc/fstab"
  grep -qx "UUID=$U /home btrfs subvol=/@home,defaults,noatime,compress=zstd:1 0 0" "$R/etc/fstab"
  grep -qx "UUID=$U /var/log btrfs subvol=/@log,defaults,noatime,compress=zstd:1 0 0" "$R/etc/fstab"
  grep -qx "UUID=$U /var/cache btrfs subvol=/@cache,defaults,noatime,compress=zstd:1 0 0" "$R/etc/fstab"
  # not mounted during the install: not invented
  ! grep -q ' /srv ' "$R/etc/fstab" || false
  # other entries kept; exactly one root line
  grep -qx 'UUID=7AFB-2A01 /boot vfat defaults,umask=0077 0 2' "$R/etc/fstab"
  grep -q '^tmpfs /tmp ' "$R/etc/fstab"
  [ "$(awk '$2=="/"' "$R/etc/fstab" | wc -l)" -eq 1 ]
  [ "$(grep -c 'rootflags=subvol=/@"' "$R/etc/default/limine")" -eq 1 ]
  # before the boot menu is written
  cmd_line="$(grep -n '^limine-update' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)"
  [ -n "$cmd_line" ]
}

@test "post leaves a correct btrfs fstab and an existing rootflags alone" {
  installed_tree
  fake_findmnt
  U=42cffd84-9c09-4fae-a3ff-75549eb9a0a9
  printf 'UUID=%s / btrfs subvol=/@,noatime 0 0\nUUID=%s /home btrfs subvol=/@home,noatime 0 0\n' "$U" "$U" >"$R/etc/fstab"
  cp "$R/etc/fstab" "$R/fstab.before"
  cp "$R/etc/default/limine" "$R/limine.before"
  run "$SCRIPTS/bass-post"
  [ "$status" -eq 0 ]
  cmp "$R/etc/fstab" "$R/fstab.before"
  cmp "$R/etc/default/limine" "$R/limine.before"
}

@test "post changes nothing about mounts when / is not btrfs" {
  installed_tree
  echo ext4 >"$FX/findmnt"
  printf 'UUID=abcd / ext4 defaults 0 1\n' >"$R/etc/fstab"
  printf 'ESP_PATH="/boot"\nKERNEL_CMDLINE[default]+="quiet rw root=UUID=abcd"\n' >"$R/etc/default/limine"
  run "$SCRIPTS/bass-post"
  grep -qx 'UUID=abcd / ext4 defaults 0 1' "$R/etc/fstab"
  ! grep -q rootflags "$R/etc/default/limine" || false
}
