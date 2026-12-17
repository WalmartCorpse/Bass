load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  EEE="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-eee-off"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  FIXD="$BASS_REPO_DIR/tests/stubs/fixtures"
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

# nic <name> <carrier 0|1> [wireless]: a fake /sys/class/net entry for a physical NIC
nic() {
  local d="$BASS_ROOT/sys/class/net/$1"
  mkdir -p "$d/device"
  echo 1 >"$d/type"
  echo "$2" >"$d/carrier"
  if [[ "${3:-}" == wireless ]]; then mkdir -p "$d/wireless"; fi
}
# link <speed>: ethtool link output
link() { printf 'Settings for enp6s0:\n\tSpeed: %sMb/s\n\tDuplex: Full\n\tLink detected: yes\n' "$1" >"$FX/ethtool"; }
dns_ok() {
  printf 'Global: 1.1.1.1#cloudflare-dns.com 9.9.9.9#dns.quad9.net\nLink 2 (enp6s0): 192.168.1.1\n' >"$FX/resolvectl.dns"
  printf 'Global: opportunistic\nLink 2 (enp6s0): no\n' >"$FX/resolvectl.dnsovertls"
}
manifest_dest() { awk -v s="$1" '$1==s {print $2}' "$SETTINGS/files.manifest"; }

# ---- static files ----------------------------------------------------------

@test "bbr and fq set exactly once across bass-settings and cachyos-settings" {
  # CachyOS-Settings fixture (commit recorded in it) sets neither key
  grep -qE '^# .*commit [0-9a-f]{40}' "$FIXD/cachyos-settings-sysctl-full.conf"
  for key in net.ipv4.tcp_congestion_control net.core.default_qdisc; do
    n=$({ grep -hE "^[[:space:]]*$key[[:space:]]*=" "$FIXD/cachyos-settings-sysctl-full.conf" "$SETTINGS"/sysctl/*.conf || true; } | wc -l)
    [ "$n" -eq 1 ]
  done
  grep -qx 'net.ipv4.tcp_congestion_control = bbr' "$SETTINGS/sysctl/91-bass-net.conf"
  grep -qx 'net.core.default_qdisc = fq' "$SETTINGS/sysctl/91-bass-net.conf"
  [ "$(manifest_dest sysctl/91-bass-net.conf)" = /usr/lib/sysctl.d/91-bass-net.conf ]
}

@test "DNS over TLS (opportunistic) to Cloudflare and Quad9" {
  f="$SETTINGS/resolved/bass-dns.conf"
  grep -qx 'DNS=1.1.1.1#cloudflare-dns.com 9.9.9.9#dns.quad9.net' "$f"
  grep -qx 'DNSOverTLS=opportunistic' "$f"
  [ "$(manifest_dest resolved/bass-dns.conf)" = /usr/lib/systemd/resolved.conf.d/bass-dns.conf ]
}

@test "NetworkManager uses resolved via cachyos-settings; Bass does not ship a second dns= key" {
  grep -qx 'dns=systemd-resolved' "$FIXD/cachyos-settings-nm-dns.conf"
  # Bass's own NM conf.d file sets only [connection] ignore-auto-dns keys, never dns=
  ! grep -q 'NetworkManager/conf.d' "$SETTINGS/files.manifest" || \
    ! grep -qE '^[[:space:]]*dns[[:space:]]*=' "$SETTINGS/networkmanager/conf.d/60-bass-dns.conf" || false
  grep -q "'cachyos-settings'" "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD"
}

@test "systemd-resolved is enabled by preset and the install script" {
  grep -qx 'enable systemd-resolved.service' "$SETTINGS/systemd/81-bass-settings.preset"
  grep -q 'systemctl preset .*systemd-resolved.service' "$SETTINGS/bass-settings.install"
}

@test "post_install still succeeds when ln fails (bind-mounted resolv.conf in a chroot)" {
  mkdir -p "$BASS_ROOT/bin"
  printf '#!/bin/sh\nexit 1\n' >"$BASS_ROOT/bin/ln"
  chmod +x "$BASS_ROOT/bin/ln"
  run env PATH="$BASS_ROOT/bin:$PATH" BASS_ROOT="$BASS_ROOT" bash -c '. "$1"; post_install' _ "$SETTINGS/bass-settings.install"
  [ "$status" -eq 0 ]
}

@test "iso ships resolv.conf as the resolved stub link and enables resolved in the live image" {
  ISO="$BASS_REPO_DIR/iso/airootfs"
  [ "$(readlink "$ISO/etc/resolv.conf")" = /run/systemd/resolve/stub-resolv.conf ]
  [ "$(readlink "$ISO/etc/systemd/system/multi-user.target.wants/systemd-resolved.service")" = /usr/lib/systemd/system/systemd-resolved.service ]
}

@test "NetworkManager dispatcher calls bass-eee-off on up for the interface" {
  d="$SETTINGS/networkmanager/50-bass-eee-off"
  [ -x "$d" ]
  [ "$(manifest_dest networkmanager/50-bass-eee-off)" = /usr/lib/NetworkManager/dispatcher.d/50-bass-eee-off ]
  grep -q '^networkmanager/50-bass-eee-off .* 755$' "$SETTINGS/files.manifest"
  # run it with a fake helper in place of /usr/lib/bass/bass-eee-off
  sed "s#/usr/lib/bass/bass-eee-off#$BASS_ROOT/helper#" "$d" >"$BASS_ROOT/disp"
  printf '#!/bin/sh\necho "helper $*" >>"%s"\n' "$BASS_TEST_LOG" >"$BASS_ROOT/helper"
  chmod +x "$BASS_ROOT/helper" "$BASS_ROOT/disp"
  run "$BASS_ROOT/disp" enp6s0 up
  [ "$status" -eq 0 ]
  assert_called "helper enp6s0"
  : >"$BASS_TEST_LOG"
  run "$BASS_ROOT/disp" enp6s0 down
  [ "$status" -eq 0 ]
  [ ! -s "$BASS_TEST_LOG" ]
}

@test "post_install points resolv.conf at the resolved stub, and leaves a correct link alone" {
  mkdir -p "$BASS_ROOT/etc" "$BASS_ROOT/bin"
  echo "nameserver 9.9.9.9" >"$BASS_ROOT/etc/resolv.conf"
  cp "$BASS_REPO_DIR/tests/stubs/systemctl" "$BASS_ROOT/bin/systemctl"
  run env PATH="$BASS_ROOT/bin:$PATH" BASS_ROOT="$BASS_ROOT" bash -c '. "$1"; post_install' _ "$SETTINGS/bass-settings.install"
  [ "$status" -eq 0 ]
  [ "$(readlink "$BASS_ROOT/etc/resolv.conf")" = /run/systemd/resolve/stub-resolv.conf ]
  assert_called "systemctl preset apparmor.service firewalld.service bass-boot-begin.service bass-boot-ok.timer bass-boot-reached.service systemd-resolved.service bluetooth.service nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service nvidia-suspend-then-hibernate.service"
  # already the right link: ln is not called again
  cp "$BASS_REPO_DIR/tests/stubs/systemctl" "$BASS_ROOT/bin/ln"
  : >"$BASS_TEST_LOG"
  run env PATH="$BASS_ROOT/bin:$PATH" BASS_ROOT="$BASS_ROOT" bash -c '. "$1"; post_install' _ "$SETTINGS/bass-settings.install"
  [ "$status" -eq 0 ]
  ! grep -q '^ln ' "$BASS_TEST_LOG" || false
}

@test "udev rule runs the eee helper for wired NICs on add and the files are packaged" {
  r="$SETTINGS/udev/70-bass-eee-off.rules"
  grep -q 'ACTION=="add"' "$r"
  grep -q 'SUBSYSTEM=="net"' "$r"
  grep -q 'RUN+="/usr/lib/bass/bass-eee-off %k"' "$r"
  [ "$(manifest_dest udev/70-bass-eee-off.rules)" = /usr/lib/udev/rules.d/70-bass-eee-off.rules ]
  grep -q 'libexec/bass-eee-off' "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  grep -q "'ethtool'" "$SETTINGS/PKGBUILD"
}

# ---- eee helper --------------------------------------------------------------

@test "eee-off runs ethtool --set-eee <iface> eee off for a wired NIC" {
  nic enp6s0 1
  run "$EEE" enp6s0
  [ "$status" -eq 0 ]
  assert_called "ethtool --set-eee enp6s0 eee off"
}

@test "eee-off skips wireless, virtual and invalid interface names" {
  nic wlp5s0 1 wireless
  mkdir -p "$BASS_ROOT/sys/class/net/docker0"
  run "$EEE" wlp5s0
  [ "$status" -eq 0 ]
  run "$EEE" docker0
  [ "$status" -eq 0 ]
  run "$EEE" '../x;y'
  [ "$status" -eq 0 ]
  run "$EEE"
  [ "$status" -eq 0 ]
  ! grep -q 'set-eee' "$BASS_TEST_LOG" || false
}

@test "eee-off exits 0 even when the NIC does not support EEE" {
  nic enp6s0 1
  echo "1 --set-eee*" >"$FX/ethtool.rc"
  run "$EEE" enp6s0
  [ "$status" -eq 0 ]
}

# ---- bass net status ---------------------------------------------------------

@test "speed 1000 is ok" {
  nic enp6s0 1
  link 1000
  printf 'EEE settings for enp6s0:\n\tEEE status: disabled\n' >"$FX/ethtool.eee"
  dns_ok
  run "$BASS" net status --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"iface":"enp6s0","speed_mbps":1000,"speed_ok":true,"eee":false,"dns":["1.1.1.1#cloudflare-dns.com","9.9.9.9#dns.quad9.net"],"dot":true}' ]
  assert_called "ethtool enp6s0"
  assert_called "ethtool --show-eee enp6s0"
}

@test "DoT status treats strict yes as on too" {
  nic enp6s0 1
  link 1000
  printf 'EEE settings for enp6s0:\n\tEEE status: disabled\n' >"$FX/ethtool.eee"
  dns_ok
  printf 'Global: yes\nLink 2 (enp6s0): no\n' >"$FX/resolvectl.dnsovertls"
  run "$BASS" net status --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"dot":true}' ]]
}

@test "NetworkManager ignores DHCP/RA DNS so only the DoT resolvers are used, without duplicating CachyOS" {
  f="$SETTINGS/networkmanager/conf.d/60-bass-dns.conf"
  grep -qx '\[connection\]' "$f"
  grep -qx 'ipv4.ignore-auto-dns=true' "$f"
  grep -qx 'ipv6.ignore-auto-dns=true' "$f"
  [ "$(manifest_dest networkmanager/conf.d/60-bass-dns.conf)" = /usr/lib/NetworkManager/conf.d/60-bass-dns.conf ]
  ! grep -q 'ignore-auto-dns' "$FIXD/cachyos-settings-nm-dns.conf" || false
}

@test "speed 2500 is ok and eee enabled is reported" {
  nic enp6s0 1
  link 2500
  printf 'EEE settings for enp6s0:\n\tEEE status: enabled - active\n' >"$FX/ethtool.eee"
  dns_ok
  run "$BASS" net status --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"speed_mbps":2500,"speed_ok":true,"eee":true'* ]]
}

@test "speed 100 warns" {
  nic enp6s0 1
  link 100
  dns_ok
  run "$BASS" net status --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"speed_mbps":100,"speed_ok":false'* ]]
  run "$BASS" net status
  [ "$status" -eq 0 ]
  [[ "$output" == *"below 1000"* ]]
}

@test "unknown speed is not ok and DoT off is reported" {
  nic enp6s0 1
  printf 'Settings for enp6s0:\n\tSpeed: Unknown!\n' >"$FX/ethtool"
  printf 'Global:\n' >"$FX/resolvectl.dns"
  printf 'Global: no\n' >"$FX/resolvectl.dnsovertls"
  run "$BASS" net status --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"speed_mbps":null,"speed_ok":false,"eee":false,"dns":[],"dot":false}' ]]
}

@test "no wired link reports not available with exit 3" {
  nic enp6s0 0
  nic wlp5s0 1 wireless
  mkdir -p "$BASS_ROOT/sys/class/net/lo" "$BASS_ROOT/sys/class/net/docker0"
  run "$BASS" net status --json
  [ "$status" -eq 3 ]
  [ "$output" = '{"available":false,"reason":"no wired network link"}' ]
  run "$BASS" net status
  [ "$status" -eq 3 ]
}

@test "wireless is never picked as the wired interface" {
  nic wlp5s0 1 wireless
  nic enp6s0 1
  link 1000
  dns_ok
  run "$BASS" net status --json
  [ "$status" -eq 0 ]
  [[ "$output" == '{"iface":"enp6s0"'* ]]
}

@test "net with a bad action is a usage error" {
  run "$BASS" net nonsense
  [ "$status" -eq 2 ]
}
