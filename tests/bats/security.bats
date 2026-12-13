load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  ROOTHELPER="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

H="$(printf 'a%.0s' {1..128})"

# efi_vars <setup_mode 0|1> <secure_boot 0|1>: write the two efivars
efi_vars() {
  local d="$BASS_ROOT/sys/firmware/efi/efivars" g=8be4df61-93ca-11d2-aa0d-00e098032b8c
  mkdir -p "$d"
  printf '\x07\x00\x00\x00\x0'"$1" >"$d/SetupMode-$g"
  printf '\x07\x00\x00\x00\x0'"$2" >"$d/SecureBoot-$g"
}
# sb_installed true|false: does sbctl have keys (sbctl status --json)
sb_installed() { printf '{"installed":%s}\n' "$1" >"$FX/sbctl.status"; }
# limine_env: a boot partition where everything is in order
limine_env() {
  local b="$BASS_ROOT/boot"
  mkdir -p "$b/EFI/limine" "$b/EFI/BOOT"
  : >"$b/EFI/limine/limine_x64.efi"
  : >"$b/EFI/BOOT/BOOTX64.EFI"
  echo splash >"$b/limine-splash.png"
  cat >"$b/limine.conf" <<CONF
wallpaper: boot():/limine-splash.png#$H
/Bass
    protocol: linux
    path: boot():/vmlinuz-linux-cachyos#$H
    module_path: boot():/initramfs-linux-cachyos.img#$H
    cmdline: root=UUID=x
CONF
  printf '/boot/EFI/limine/limine_x64.efi is signed\n/boot/EFI/BOOT/BOOTX64.EFI is signed\n' >"$FX/sbctl.verify"
}
# full_setup: Setup Mode on, keys not yet created, Limine ready
full_setup() { efi_vars 1 0; sb_installed false; limine_env; }
make_efi() { mkdir -p "$BASS_ROOT/sys/firmware/efi"; }
# line_no <exact log line>: print its line number in the call log
line_no() { grep -nxF -- "$1" "$BASS_TEST_LOG" | head -n 1 | cut -d: -f1; }

# ---- static files ----------------------------------------------------------

@test "hardening sysctl has the three Bass keys; kptr_restrict comes from CachyOS" {
  f="$SETTINGS/sysctl/90-bass-hardening.conf"
  # no active setting (the explanatory comment may mention it)
  ! grep -v '^[[:space:]]*#' "$f" | grep -q 'kptr_restrict' || false
  # provided by CachyOS-Settings instead (fixture of its sysctl file)
  grep -qx 'kernel.kptr_restrict = 2' "$BASS_REPO_DIR/tests/stubs/fixtures/cachyos-settings-sysctl.conf"
  grep -qx 'kernel.dmesg_restrict = 1' "$f"
  grep -qx 'kernel.unprivileged_bpf_disabled = 1' "$f"
  grep -qx 'net.core.bpf_jit_harden = 2' "$f"
}

@test "no file in packages/ contains mitigations=off" {
  run grep -rIn 'mitigations=off' "$BASS_REPO_DIR/packages"
  [ "$status" -eq 1 ]
}

@test "firewall zone drops inbound except steam and dhcpv6" {
  z="$SETTINGS/firewalld/zones/bass.xml"
  xmllint --noout "$z"
  grep -q '<zone target="DROP"' "$z"
  [ "$(grep -c '<service ' "$z")" -eq 3 ]
  grep -q '<service name="dhcpv6-client"/>' "$z"
  grep -q '<service name="steam-streaming"/>' "$z"
  grep -q '<service name="steam-lan-transfer"/>' "$z"
  ! grep -q '<port ' "$z" || false
  ! grep -q '<rule' "$z" || false
}

@test "default zone is set by the install script, not by a shipped firewalld.conf" {
  inst="$SETTINGS/bass-settings.install"
  grep -q 'firewall-offline-cmd --set-default-zone=bass' "$inst"
  ! grep -q 'firewalld.conf' "$SETTINGS/files.manifest" || false
}

@test "paru reviews PKGBUILDs" {
  f="$SETTINGS/paru/paru.conf"
  [ -f "$f" ]
  ! grep -qi '^[^#]*SkipReview' "$f" || false
  awk '{print $2}' "$SETTINGS/files.manifest" | grep -qx /etc/skel/.config/paru/paru.conf
}

@test "kernel cmdline snippet appends the LSM list" {
  f="$SETTINGS/kernel-cmdline/bass-lsm.conf"
  grep -qx 'KERNEL_CMDLINE\[default\]+=" lsm=landlock,lockdown,yama,integrity,apparmor,bpf"' "$f"
}

@test "presets enable apparmor, firewalld and the update reminder" {
  grep -qx 'enable apparmor.service' "$SETTINGS/systemd/81-bass-settings.preset"
  grep -qx 'enable firewalld.service' "$SETTINGS/systemd/81-bass-settings.preset"
  grep -qx 'enable bass-update-reminder.timer' "$SETTINGS/systemd/81-bass-settings-user.preset"
  ! grep -rq 'apparmor' "$BASS_REPO_DIR/packages/bass-cli/systemd" || false
}

@test "update reminder is a weekly persistent timer that runs notify-send" {
  t="$SETTINGS/systemd/bass-update-reminder.timer"
  s="$SETTINGS/systemd/bass-update-reminder.service"
  grep -qx 'OnCalendar=weekly' "$t"
  grep -qx 'Persistent=true' "$t"
  grep -qx 'WantedBy=timers.target' "$t"
  grep -q '^ExecStart=/usr/bin/notify-send ' "$s"
}

@test "zen policy force-installs uBlock Origin where the Flatpak systemconfig extension reads it" {
  f="$SETTINGS/zen/policies.json"
  jq -e '.policies.ExtensionSettings["uBlock0@raymondhill.net"].installation_mode == "force_installed"' "$f"
  jq -e '.policies.ExtensionSettings["uBlock0@raymondhill.net"].install_url | startswith("https://addons.mozilla.org/")' "$f"
  # flathub manifest of app.zen_browser.zen: add-extensions app.zen_browser.zen.systemconfig, directory etc/zen
  grep -qx 'zen/policies.json /var/lib/flatpak/extension/app.zen_browser.zen.systemconfig/x86_64/stable/policies/policies.json 644' "$SETTINGS/files.manifest"
  ! grep -q '/usr/share/bass/zen' "$SETTINGS/files.manifest" || false
}

@test "install script sets presets and zone on install only" {
  grep -q '^post_install()' "$SETTINGS/bass-settings.install"
  # post_upgrade (1.1+) may only preset units that are new in that version,
  # gated by version: never the zone, never the units from the first install.
  local up
  up="$(sed -n '/^post_upgrade()/,/^}/p' "$SETTINGS/bass-settings.install")"
  if [ -n "$up" ]; then
    ! grep -qE 'firewall|bass-update-reminder|bass-backup|bass-steam-compat|apparmor|resolved' <<<"$up" || false
    grep -q 'vercmp' <<<"$up"
  fi
}

@test "sbctl and jq are bass-cli dependencies, not bass-settings" {
  grep -q "^depends=.*'sbctl'" "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  grep -q "^depends=.*'jq'" "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  ! grep -qE "^depends=.*'(sbctl|jq)'" "$SETTINGS/PKGBUILD" || false
}

# ---- bass security status --------------------------------------------------

@test "status --json reads efivars, firewall-cmd, findmnt and lsblk" {
  efi_vars 0 1
  echo running >"$FX/firewall-cmd"
  mkdir -p "$BASS_ROOT/sys/module/apparmor/parameters"
  echo Y >"$BASS_ROOT/sys/module/apparmor/parameters/enabled"
  echo '/dev/mapper/cryptroot[/@]' >"$FX/findmnt"
  printf 'btrfs\ncrypt\npart\ndisk\n' >"$FX/lsblk"
  run "$BASS" security status --json
  [ "$status" -eq 0 ]
  assert_called "firewall-cmd --state"
  assert_called "findmnt -nvo SOURCE /"
  assert_called "lsblk -nso TYPE /dev/mapper/cryptroot"
  ! grep -q '^sbctl' "$BASS_TEST_LOG" || false
  [ "$(jq -cS . <<<"$output")" = '{"apparmor":true,"encryption":true,"firewall":true,"secureboot":true,"setup_mode":false}' ]
  [ "$(jq -r 'keys_unsorted | join(",")' <<<"$output")" = "firewall,secureboot,setup_mode,encryption,apparmor" ]
}

@test "status detects LUKS under LVM" {
  echo /dev/mapper/vg-root >"$FX/findmnt"
  printf 'lvm\ncrypt\npart\ndisk\n' >"$FX/lsblk"
  run "$BASS" security status --json
  [ "$(jq -r .encryption <<<"$output")" = true ]
}

@test "status reports false for stopped firewall, setup mode, no encryption" {
  efi_vars 1 0
  echo "not running" >"$FX/firewall-cmd"
  printf '252 *\n' >"$FX/firewall-cmd.rc"
  echo '/dev/nvme0n1p2[/@]' >"$FX/findmnt"
  printf 'part\ndisk\n' >"$FX/lsblk"
  run "$BASS" security status --json
  [ "$status" -eq 0 ]
  [ "$(jq -cS . <<<"$output")" = '{"apparmor":false,"encryption":false,"firewall":false,"secureboot":false,"setup_mode":true}' ]
}

@test "status with no tools installed is all false and exits 0" {
  mkdir -p "$BASS_ROOT/bin"
  ln -s "$(command -v jq)" "$BASS_ROOT/bin/jq"
  PATH="$BASS_ROOT/bin" run "$(command -v bash)" "$BASS" security status --json
  [ "$status" -eq 0 ]
  [ "$(jq -cS . <<<"$output")" = '{"apparmor":false,"encryption":false,"firewall":false,"secureboot":false,"setup_mode":false}' ]
}

@test "status human output is plain" {
  efi_vars 0 1
  run "$BASS" security status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Firewall:"* && "$output" == *"Secure Boot:"* && "$output" == *"AppArmor:"* ]]
}

# ---- secureboot-setup ------------------------------------------------------

@test "secureboot-setup refuses outside setup mode" {
  make_efi
  efi_vars 0 1
  run "$BASS" security secureboot-setup
  [ "$status" -eq 3 ]
  [[ "$output" == *"Setup Mode"* ]]
  ! grep -q 'enroll-keys\|create-keys\|bass-root' "$BASS_TEST_LOG" || false
}

@test "bass-root secureboot-setup re-checks setup mode itself" {
  efi_vars 0 1
  run "$ROOTHELPER" secureboot-setup
  [ "$status" -eq 3 ]
  [[ "$output" == *"Setup Mode"* ]]
  ! grep -q 'enroll-keys\|create-keys\|limine' "$BASS_TEST_LOG" || false
}

@test "secureboot-setup refuses on a non-UEFI boot" {
  run "$BASS" security secureboot-setup
  [ "$status" -eq 3 ]
  ! grep -q 'enroll-keys' "$BASS_TEST_LOG" || false
}

@test "secureboot-setup without sbctl exits 3" {
  mkdir -p "$BASS_ROOT/bin"
  ln -s "$(command -v jq)" "$BASS_ROOT/bin/jq"
  PATH="$BASS_ROOT/bin" run "$(command -v bash)" "$BASS" security secureboot-setup
  [ "$status" -eq 3 ]
}

@test "secureboot-setup enrolls with Microsoft keys" {
  full_setup
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  assert_called "sbctl enroll-keys -m"
  ! grep -q 'firmware-builtin' "$BASS_TEST_LOG" || false
}

@test "secureboot-setup runs keys, Microsoft enroll, Limine config enroll, update in order" {
  full_setup
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  [[ "$output" == *"turn Secure Boot on"* ]]
  a="$(line_no 'sbctl create-keys')"
  b="$(line_no 'sbctl enroll-keys -m')"
  c="$(line_no 'limine-enroll-config')"
  d="$(line_no 'limine-update')"
  [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ -n "$d" ]
  [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ]
  # kernels are hash-verified by Limine, never sbctl-signed
  ! grep -qE 'sbctl sign|sbctl-batch-sign' "$BASS_TEST_LOG" || false
  [ -f "$BASS_ROOT/var/lib/bass/secureboot-keys-enrolled" ]
}

@test "secureboot-setup configures limine for config enrollment and snapshot entries" {
  full_setup
  mkdir -p "$BASS_ROOT/etc/default"
  printf 'KERNEL_CMDLINE[default]="root=UUID=x"\nENABLE_ENROLL_LIMINE_CONFIG=no\n' >"$BASS_ROOT/etc/default/limine"
  chmod 640 "$BASS_ROOT/etc/default/limine"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  f="$BASS_ROOT/etc/default/limine"
  grep -qx 'ENABLE_ENROLL_LIMINE_CONFIG=yes' "$f"
  grep -qx 'COMMANDS_BEFORE_SAVE="limine-reset-enroll"' "$f"
  grep -qx 'COMMANDS_AFTER_SAVE="/usr/lib/bass/bass-root limine-rehash"' "$f"
  grep -qx 'KERNEL_CMDLINE\[default\]="root=UUID=x"' "$f"
  [ "$(grep -c '^ENABLE_ENROLL_LIMINE_CONFIG=' "$f")" -eq 1 ]
  [ "$(stat -c %a "$f")" = 640 ]
  [ -z "$(ls "$BASS_ROOT/etc/default" | grep -v '^limine$')" ]
  # idempotent
  : >"$BASS_TEST_LOG"
  run "$ROOTHELPER" secureboot-setup
  [ "$status" -eq 0 ]
  [ "$(grep -c '^COMMANDS_AFTER_SAVE=' "$f")" -eq 1 ]
}

@test "secureboot-setup does not overwrite a different COMMANDS_AFTER_SAVE" {
  full_setup
  mkdir -p "$BASS_ROOT/etc/default"
  echo 'COMMANDS_AFTER_SAVE="my-own-thing"' >"$BASS_ROOT/etc/default/limine"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
  [[ "$output" == *"Do NOT turn Secure Boot on"* ]]
  grep -qx 'COMMANDS_AFTER_SAVE="my-own-thing"' "$BASS_ROOT/etc/default/limine"
  [ -z "$(ls "$BASS_ROOT/etc/default" | grep -v '^limine$')" ]
  ! grep -qx 'limine-enroll-config' "$BASS_TEST_LOG" || false
}

@test "secureboot-setup upgrades the old plain limine-enroll-config after-save command" {
  full_setup
  mkdir -p "$BASS_ROOT/etc/default"
  echo 'COMMANDS_AFTER_SAVE="limine-enroll-config"' >"$BASS_ROOT/etc/default/limine"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  grep -qx 'COMMANDS_AFTER_SAVE="/usr/lib/bass/bass-root limine-rehash"' "$BASS_ROOT/etc/default/limine"
  [ "$(grep -c '^COMMANDS_AFTER_SAVE=' "$BASS_ROOT/etc/default/limine")" -eq 1 ]
}

@test "limine-rehash (run by limine-update after it regenerates limine.conf) restores the wallpaper hash and re-enrolls" {
  full_setup
  sed -i 's|^wallpaper: .*|wallpaper: boot():/limine-splash.png|' "$BASS_ROOT/boot/limine.conf"
  want="$(b2sum "$BASS_ROOT/boot/limine-splash.png" | cut -d' ' -f1)"
  : >"$BASS_TEST_LOG"
  run "$ROOTHELPER" limine-rehash
  [ "$status" -eq 0 ]
  grep -qx "wallpaper: boot():/limine-splash.png#$want" "$BASS_ROOT/boot/limine.conf"
  assert_called "limine-enroll-config"
}

@test "limine-rehash still enrolls when nothing needed hashing, and fails if a path has no hash" {
  full_setup
  : >"$BASS_TEST_LOG"
  run "$ROOTHELPER" limine-rehash
  [ "$status" -eq 0 ]
  assert_called "limine-enroll-config"
  sed -i 's|^\(    module_path: .*\)#.*$|\1|' "$BASS_ROOT/boot/limine.conf"
  : >"$BASS_TEST_LOG"
  run "$ROOTHELPER" limine-rehash
  [ "$status" -eq 1 ]
  ! grep -qx 'limine-enroll-config' "$BASS_TEST_LOG" || false
}

@test "secureboot-setup keeps existing Bass keys" {
  full_setup
  sb_installed true
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  ! grep -qx 'sbctl create-keys' "$BASS_TEST_LOG" || false
  assert_called "sbctl enroll-keys -m"
}

@test "secureboot-setup stops if enrolling fails" {
  full_setup
  printf '1 enroll-keys*\n' >"$FX/sbctl.rc"
  run "$BASS" security secureboot-setup
  [ "$status" -ne 0 ]
  ! grep -q 'limine' "$BASS_TEST_LOG" || false
  [ ! -e "$BASS_ROOT/var/lib/bass/secureboot-keys-enrolled" ]
}

@test "after a failed Limine step, running again resumes without Setup Mode" {
  full_setup
  printf '1\n' >"$FX/limine-update.rc"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
  [[ "$output" == *"Do NOT turn Secure Boot on"* ]]
  [[ "$output" != *"turn Secure Boot on."* ]]
  # firmware left Setup Mode after enrolling
  efi_vars 0 0
  rm "$FX/limine-update.rc"
  : >"$BASS_TEST_LOG"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  ! grep -q 'enroll-keys\|create-keys' "$BASS_TEST_LOG" || false
  assert_called "limine-enroll-config"
  assert_called "limine-update"
}

@test "resume path still fails plainly if the Limine step fails again" {
  full_setup
  printf '1 *\n' >"$FX/limine-enroll-config.rc"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
  efi_vars 0 0
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
  [[ "$output" == *"Do NOT turn Secure Boot on"* ]]
}

@test "root exit code 3 passes through the user command" {
  full_setup
  # user side thinks it is fine (marker present) but root side sees Setup Mode off
  efi_vars 0 0
  mkdir -p "$BASS_ROOT/var/lib/bass"
  rm -f "$BASS_ROOT/var/lib/bass/secureboot-keys-enrolled"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 3 ]
}

@test "success is not reported when a Limine EFI file is unsigned" {
  full_setup
  printf '/boot/EFI/limine/limine_x64.efi is signed\n/boot/EFI/BOOT/BOOTX64.EFI is not signed\n' >"$FX/sbctl.verify"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
  [[ "$output" == *"not signed"* && "$output" == *"Do NOT turn Secure Boot on"* ]]
  [[ "$output" != *"is ready"* ]]
}

@test "success is not reported when sbctl verify lists no Limine file" {
  full_setup
  : >"$FX/sbctl.verify"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
}

@test "success is not reported when no Limine EFI file exists" {
  full_setup
  rm -r "$BASS_ROOT/boot/EFI"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
}

@test "success is not reported when a limine.conf path lacks a hash" {
  full_setup
  sed -i 's|^\(    path: .*\)#.*$|\1|' "$BASS_ROOT/boot/limine.conf"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
  [[ "$output" == *"no BLAKE2 hash"* ]]
}

@test "success is not reported when module_path lacks a hash" {
  full_setup
  sed -i 's|^\(    module_path: .*\)#.*$|\1|' "$BASS_ROOT/boot/limine.conf"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
}

@test "a wallpaper without a hash is hashed and the config re-enrolled" {
  full_setup
  sed -i 's|^wallpaper: .*|wallpaper: boot():/limine-splash.png|' "$BASS_ROOT/boot/limine.conf"
  want="$(b2sum "$BASS_ROOT/boot/limine-splash.png" | cut -d' ' -f1)"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  grep -qx "wallpaper: boot():/limine-splash.png#$want" "$BASS_ROOT/boot/limine.conf"
  [ "$(grep -cx 'limine-enroll-config' "$BASS_TEST_LOG")" -eq 2 ]
  last_enroll="$(grep -nx 'limine-enroll-config' "$BASS_TEST_LOG" | tail -n1 | cut -d: -f1)"
  [ "$last_enroll" -gt "$(line_no 'limine-update')" ]
}

@test "a wallpaper file that cannot be found fails" {
  full_setup
  sed -i 's|^wallpaper: .*|wallpaper: boot():/missing.png|' "$BASS_ROOT/boot/limine.conf"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 1 ]
}

# ---- kernel-lsm (kernel command line) --------------------------------------

lsm_env() {
  mkdir -p "$BASS_ROOT/etc/default" "$BASS_ROOT/usr/share/bass/limine"
  cp "$SETTINGS/kernel-cmdline/bass-lsm.conf" "$BASS_ROOT/usr/share/bass/limine/bass-lsm.conf"
}

@test "kernel-lsm appends LSM list after existing cmdline and runs limine-update" {
  lsm_env
  printf 'KERNEL_CMDLINE[default]="quiet root=UUID=x"\n' >"$BASS_ROOT/etc/default/limine"
  run "$ROOTHELPER" kernel-lsm
  [ "$status" -eq 0 ]
  f="$BASS_ROOT/etc/default/limine"
  grep -qx 'KERNEL_CMDLINE\[default\]="quiet root=UUID=x"' "$f"
  grep -q 'lsm=landlock,lockdown,yama,integrity,apparmor,bpf' "$f"
  [ "$(grep -n 'root=UUID' "$f" | cut -d: -f1)" -lt "$(grep -n 'lsm=' "$f" | cut -d: -f1)" ]
  assert_called "limine-update"
  : >"$BASS_TEST_LOG"
  run "$ROOTHELPER" kernel-lsm
  [ "$status" -eq 0 ]
  [ "$(grep -c 'lsm=' "$f")" -eq 1 ]
}

@test "kernel-lsm refuses when it could replace the live cmdline" {
  lsm_env
  run "$ROOTHELPER" kernel-lsm
  [ "$status" -eq 3 ]
  [ ! -e "$BASS_ROOT/etc/default/limine" ]
  printf 'ENABLE_ENROLL_LIMINE_CONFIG=yes\n' >"$BASS_ROOT/etc/default/limine"
  run "$ROOTHELPER" kernel-lsm
  [ "$status" -eq 3 ]
  ! grep -q lsm= "$BASS_ROOT/etc/default/limine" || false
  ! grep -q limine-update "$BASS_TEST_LOG" || false
}

@test "kernel-lsm seeds from /etc/kernel/cmdline when limine has no cmdline yet" {
  lsm_env
  mkdir -p "$BASS_ROOT/etc/kernel"
  echo 'root=UUID=abc rootflags=subvol=@ rw' >"$BASS_ROOT/etc/kernel/cmdline"
  run "$ROOTHELPER" kernel-lsm
  [ "$status" -eq 0 ]
  f="$BASS_ROOT/etc/default/limine"
  grep -qx 'KERNEL_CMDLINE\[default\]="root=UUID=abc rootflags=subvol=@ rw"' "$f"
  grep -q 'lsm=' "$f"
}

@test "kernel-lsm rejects a backslash in /etc/kernel/cmdline and leaves no temp files" {
  lsm_env
  mkdir -p "$BASS_ROOT/etc/kernel"
  printf 'root=UUID=abc a\\b\n' >"$BASS_ROOT/etc/kernel/cmdline"
  run "$ROOTHELPER" kernel-lsm
  [ "$status" -eq 1 ]
  [ -z "$(ls "$BASS_ROOT/etc/default")" ]
}

@test "kernel-lsm keeps the file mode and leaves no temp file" {
  lsm_env
  printf 'KERNEL_CMDLINE[default]="quiet"\n' >"$BASS_ROOT/etc/default/limine"
  chmod 600 "$BASS_ROOT/etc/default/limine"
  run "$ROOTHELPER" kernel-lsm
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$BASS_ROOT/etc/default/limine")" = 600 ]
  [ "$(ls "$BASS_ROOT/etc/default")" = limine ]
}

@test "bass-root allow-list has the new actions" {
  run "$ROOTHELPER" frobnicate
  [ "$status" -eq 2 ]
}

@test "paru does not rebuild devel packages; update reminder points at Control Center" {
  ! grep -qE '^[[:space:]]*(Devel|DevelSuffixes)\b' "$SETTINGS/paru/paru.conf" || false
  s="$SETTINGS/systemd/bass-update-reminder.service"
  grep -q 'Bass Control Center' "$s"
  ! grep -qi 'discover' "$s" || false
  ! grep -qE 'paru' "$s" || false
}
