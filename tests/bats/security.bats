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

# sb_status <installed> <setup_mode> <secure_boot>: sbctl status --json fixture
sb_status() {
  printf '{"installed":%s,"setup_mode":%s,"secure_boot":%s,"vendors":[]}\n' "$1" "$2" "$3" >"$FX/sbctl"
}
make_efi() { mkdir -p "$BASS_ROOT/sys/firmware/efi"; }
# line_no <exact log line>: print its line number in the call log
line_no() { grep -nxF -- "$1" "$BASS_TEST_LOG" | head -n 1 | cut -d: -f1; }

# ---- static files ----------------------------------------------------------

@test "hardening sysctl has the four keys" {
  f="$SETTINGS/sysctl/90-bass-hardening.conf"
  grep -qx 'kernel.kptr_restrict = 2' "$f"
  grep -qx 'kernel.dmesg_restrict = 1' "$f"
  grep -qx 'kernel.unprivileged_bpf_disabled = 1' "$f"
  grep -qx 'net.core.bpf_jit_harden = 2' "$f"
}

@test "no file in packages/ contains mitigations=off" {
  run grep -rIn 'mitigations=off' "$BASS_REPO_DIR/packages"
  [ "$status" -eq 1 ]
}

@test "firewall zone drops inbound except steam" {
  z="$SETTINGS/firewalld/zones/bass.xml"
  xmllint --noout "$z"
  grep -q '<zone target="DROP"' "$z"
  [ "$(grep -c '<service ' "$z")" -eq 2 ]
  grep -q '<service name="steam-streaming"/>' "$z"
  grep -q '<service name="steam-lan-transfer"/>' "$z"
  ! grep -q '<port ' "$z"
  ! grep -q '<rule' "$z"
}

@test "default zone is set by the install script, not by a shipped firewalld.conf" {
  inst="$SETTINGS/bass-settings.install"
  grep -q 'firewall-offline-cmd --set-default-zone=bass' "$inst"
  ! grep -q 'firewalld.conf' "$SETTINGS/files.manifest"
}

@test "paru reviews PKGBUILDs" {
  f="$SETTINGS/paru/paru.conf"
  [ -f "$f" ]
  ! grep -qi '^[^#]*SkipReview' "$f"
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
  ! grep -rq 'apparmor' "$BASS_REPO_DIR/packages/bass-cli/systemd"
}

@test "update reminder is a weekly persistent timer that runs notify-send" {
  t="$SETTINGS/systemd/bass-update-reminder.timer"
  s="$SETTINGS/systemd/bass-update-reminder.service"
  grep -qx 'OnCalendar=weekly' "$t"
  grep -qx 'Persistent=true' "$t"
  grep -qx 'WantedBy=timers.target' "$t"
  grep -q '^ExecStart=/usr/bin/notify-send ' "$s"
}

@test "zen policy force-installs uBlock Origin" {
  f="$SETTINGS/zen/policies.json"
  jq -e '.policies.ExtensionSettings["uBlock0@raymondhill.net"].installation_mode == "force_installed"' "$f"
  jq -e '.policies.ExtensionSettings["uBlock0@raymondhill.net"].install_url | startswith("https://addons.mozilla.org/")' "$f"
}

# ---- bass security status --------------------------------------------------

@test "status --json reads sbctl and firewall-cmd" {
  make_efi
  sb_status true false true
  echo running >"$FX/firewall-cmd"
  mkdir -p "$BASS_ROOT/sys/module/apparmor/parameters"
  echo Y >"$BASS_ROOT/sys/module/apparmor/parameters/enabled"
  printf 'crypt /\n' >"$FX/lsblk"
  run "$BASS" security status --json
  [ "$status" -eq 0 ]
  assert_called "sbctl status --json"
  assert_called "firewall-cmd --state"
  [ "$(jq -cS . <<<"$output")" = '{"apparmor":true,"encryption":true,"firewall":true,"secureboot":true,"setup_mode":false}' ]
  [ "$(jq -r 'keys_unsorted | join(",")' <<<"$output")" = "firewall,secureboot,setup_mode,encryption,apparmor" ]
}

@test "status reports false for stopped firewall, setup mode, no encryption" {
  sb_status true true false
  echo "not running" >"$FX/firewall-cmd"
  printf '252 *\n' >"$FX/firewall-cmd.rc"
  printf 'part /boot\nbtrfs /\n' >"$FX/lsblk"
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
  sb_status true false true
  run "$BASS" security status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Firewall:"* && "$output" == *"Secure Boot:"* && "$output" == *"AppArmor:"* ]]
}

# ---- secureboot-setup ------------------------------------------------------

@test "secureboot-setup refuses outside setup mode" {
  make_efi
  sb_status true false true
  run "$BASS" security secureboot-setup
  [ "$status" -eq 3 ]
  [[ "$output" == *"Setup Mode"* ]]
  ! grep -q 'enroll-keys\|create-keys\|bass-root' "$BASS_TEST_LOG"
}

@test "bass-root secureboot-setup re-checks setup mode itself" {
  make_efi
  sb_status true false true
  run "$ROOTHELPER" secureboot-setup
  [ "$status" -eq 3 ]
  [[ "$output" == *"Setup Mode"* ]]
  ! grep -q 'enroll-keys\|create-keys\|limine' "$BASS_TEST_LOG"
}

@test "secureboot-setup refuses on a non-UEFI boot" {
  sb_status true true false
  run "$BASS" security secureboot-setup
  [ "$status" -eq 3 ]
  ! grep -q 'enroll-keys' "$BASS_TEST_LOG"
}

@test "secureboot-setup without sbctl exits 3" {
  mkdir -p "$BASS_ROOT/bin"
  ln -s "$(command -v jq)" "$BASS_ROOT/bin/jq"
  PATH="$BASS_ROOT/bin" run "$(command -v bash)" "$BASS" security secureboot-setup
  [ "$status" -eq 3 ]
}

@test "secureboot-setup enrolls with Microsoft keys" {
  make_efi
  sb_status false true false
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  assert_called "sbctl enroll-keys -m"
  ! grep -q 'firmware-builtin' "$BASS_TEST_LOG"
}

@test "secureboot-setup runs keys, Microsoft enroll, Limine config enroll, update in order" {
  make_efi
  sb_status false true false
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  a="$(line_no 'sbctl create-keys')"
  b="$(line_no 'sbctl enroll-keys -m')"
  c="$(line_no 'limine-enroll-config')"
  d="$(line_no 'limine-update')"
  [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ -n "$d" ]
  [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ]
  # kernels are hash-verified by Limine, never sbctl-signed
  ! grep -qE 'sbctl sign|sbctl-batch-sign' "$BASS_TEST_LOG"
}

@test "secureboot-setup configures limine for config enrollment and snapshot entries" {
  make_efi
  sb_status false true false
  mkdir -p "$BASS_ROOT/etc/default"
  printf 'KERNEL_CMDLINE[default]="root=UUID=x"\nENABLE_ENROLL_LIMINE_CONFIG=no\n' >"$BASS_ROOT/etc/default/limine"
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  f="$BASS_ROOT/etc/default/limine"
  grep -qx 'ENABLE_ENROLL_LIMINE_CONFIG=yes' "$f"
  grep -qx 'COMMANDS_BEFORE_SAVE="limine-reset-enroll"' "$f"
  grep -qx 'COMMANDS_AFTER_SAVE="limine-enroll-config"' "$f"
  grep -qx 'KERNEL_CMDLINE\[default\]="root=UUID=x"' "$f"
  [ "$(grep -c '^ENABLE_ENROLL_LIMINE_CONFIG=' "$f")" -eq 1 ]
  # idempotent
  : >"$BASS_TEST_LOG"
  run "$ROOTHELPER" secureboot-setup
  [ "$status" -eq 0 ]
  [ "$(grep -c '^COMMANDS_AFTER_SAVE=' "$f")" -eq 1 ]
}

@test "secureboot-setup keeps existing Bass keys" {
  make_efi
  sb_status true true false
  run "$BASS" security secureboot-setup
  [ "$status" -eq 0 ]
  ! grep -qx 'sbctl create-keys' "$BASS_TEST_LOG"
  assert_called "sbctl enroll-keys -m"
}

@test "secureboot-setup stops if enrolling fails" {
  make_efi
  sb_status false true false
  printf '1 enroll-keys*\n' >"$FX/sbctl.rc"
  run "$BASS" security secureboot-setup
  [ "$status" -ne 0 ]
  ! grep -q 'limine' "$BASS_TEST_LOG"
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
  ! grep -q lsm= "$BASS_ROOT/etc/default/limine"
  ! grep -q limine-update "$BASS_TEST_LOG"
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

@test "bass-root allow-list has the new actions" {
  run "$ROOTHELPER" frobnicate
  [ "$status" -eq 2 ]
}
