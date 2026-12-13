load helpers
bats_require_minimum_version 1.5.0

# bass rescue runs from the live USB. Root half runs through pkexec-direct.
# lsblk prints a fixture; btrfs is a small per-test fake (below) that logs like
# the generic stubs but also creates the destination of `subvolume snapshot`,
# so the rename steps of set-default run against a real directory tree.

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  FX="$BASS_ROOT/fx"
  mkdir -p "$FX"
  export BASS_STUB_FIXTURES="$FX"
  # one ext4 USB partition, the ESP, and the installed Bass Btrfs root
  printf '/dev/sdb1 iso9660\n/dev/nvme0n1p1 vfat\n/dev/nvme0n1p2 btrfs\n' >"$FX/lsblk"
  cat >"$FX/btrfs-list" <<'EOF'
ID 256 gen 900 top level 5 path @
ID 257 gen 900 top level 5 path @home
ID 258 gen 880 top level 5 path @log
ID 260 gen 870 top level 256 path @/.snapshots
ID 261 gen 100 top level 260 path @/.snapshots/1/snapshot
ID 270 gen 800 top level 260 path @/.snapshots/11/snapshot
ID 271 gen 801 top level 260 path @/.snapshots/12/snapshot
EOF
  FAKEBIN="$BASS_ROOT/fakebin"
  mkdir -p "$FAKEBIN"
  cat >"$FAKEBIN/btrfs" <<'EOF'
#!/usr/bin/env bash
printf 'btrfs %s\n' "$*" >>"$BASS_TEST_LOG"
case "$1 $2" in
  "subvolume list") cat "$BASS_STUB_FIXTURES/btrfs-list" ;;
  "subvolume snapshot") cp -a "$3" "$4" ;;
  "subvolume show") echo "	Subvolume ID: 		777" ;;
esac
exit 0
EOF
  chmod +x "$FAKEBIN/btrfs"
  export PATH="$FAKEBIN:$PATH"

  TOP="$BASS_ROOT/run/bass/rescue/top"
  mkdir -p "$TOP/@/usr/lib" "$TOP/@/.snapshots/1/snapshot" \
    "$TOP/@/.snapshots/11/snapshot/etc" "$TOP/@/.snapshots/12/snapshot" \
    "$TOP/@/var/lib/bass/reports" "$TOP/@/etc"
  printf 'NAME="Bass"\nID=bass\nPRETTY_NAME="Bass 1.0"\n' >"$TOP/@/usr/lib/os-release"
  mkdir -p "$TOP/@/.snapshots/11/snapshot/.snapshots"
  echo "marker-11" >"$TOP/@/.snapshots/11/snapshot/etc/which"
  cat >"$TOP/@/.snapshots/11/info.xml" <<'EOF'
<?xml version="1.0"?>
<snapshot>
  <type>pre</type>
  <num>11</num>
  <date>2026-12-12 18:00:00</date>
  <description>pacman -Syu</description>
</snapshot>
EOF
  cat >"$TOP/@/.snapshots/12/info.xml" <<'EOF'
<?xml version="1.0"?>
<snapshot>
  <type>post</type>
  <num>12</num>
  <date>2026-12-12 18:03:41</date>
  <description>pacman -Syu</description>
</snapshot>
EOF
  printf 'UUID=AAAA-BBBB /boot vfat defaults 0 2\nUUID=1234 / btrfs subvol=/@ 0 0\n' >"$TOP/@/etc/fstab"
  # what `mount -o subvol=@` would show on the root mount point
  mkdir -p "$BASS_ROOT/run/bass/rescue/root/etc"
  cp "$TOP/@/etc/fstab" "$BASS_ROOT/run/bass/rescue/root/etc/fstab"
}
teardown() { teardown_bass_env; }

live() { mkdir -p "$BASS_ROOT/run/archiso"; }

@test "rescue refuses to run on an installed system (exit 2)" {
  for a in "" list "set-default 11" chroot report; do
    # shellcheck disable=SC2086
    run "$BASS" rescue $a
    [ "$status" -eq 2 ]
    [[ "$output" == *"live"* ]]
  done
  ! grep -qE '^(mount|btrfs|arch-chroot|pkexec-direct)' "$BASS_TEST_LOG" || false
}

@test "bass-root rescue also refuses outside the live system" {
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" rescue list
  [ "$status" -eq 2 ]
  ! grep -qE '^(mount|btrfs)' "$BASS_TEST_LOG" || false
}

@test "rescue lists snapshots of the detected Bass volume" {
  live
  run "$BASS" rescue list
  [ "$status" -eq 0 ]
  assert_called "mount -o ro,subvolid=5 /dev/nvme0n1p2 $TOP"
  ! grep -q 'remount,rw' "$BASS_TEST_LOG" || false
  ! grep -q "^mount .*/dev/nvme0n1p1" "$BASS_TEST_LOG" || false
  [[ "$output" == *"/dev/nvme0n1p2"* ]]
  [[ "$output" == *"11"*"2026-12-12 18:00:00"*"pacman -Syu"* ]]
  [[ "$output" == *"12"*"2026-12-12 18:03:41"* ]]
  [[ "$output" == *"1"* ]]
  assert_called "umount $TOP"
}

@test "rescue list --json gives device and snapshot ids" {
  live
  run --separate-stderr "$BASS" rescue list --json
  [ "$status" -eq 0 ]
  [ "$(jq -r .device <<<"$output")" = "/dev/nvme0n1p2" ]
  [ "$(jq -c '[.snapshots[].id]' <<<"$output")" = "[1,11,12]" ]
  [ "$(jq -r '.snapshots[1].description' <<<"$output")" = "pacman -Syu" ]
}

@test "rescue with no Bass volume exits 3" {
  live
  printf 'NAME="Fedora"\nID=fedora\n' >"$TOP/@/usr/lib/os-release"
  run "$BASS" rescue list
  [ "$status" -eq 3 ]
  [[ "$output" == *"no installed Bass"* ]]
}

@test "rescue set-default calls btrfs subvolume set-default with the chosen snapshot" {
  live
  run "$BASS" rescue set-default 11
  [ "$status" -eq 0 ]
  # a writable copy of snapshot 11 becomes @; the broken @ is kept aside
  grep -qE "^btrfs subvolume snapshot $TOP/@/\.snapshots/11/snapshot $TOP/@bass-restore-[0-9-]+$" "$BASS_TEST_LOG"
  assert_called "btrfs subvolume set-default 777 $TOP"
  assert_called "mount -o remount,rw $TOP"
  rw="$(grep -n 'remount,rw' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)"
  snap="$(grep -n '^btrfs subvolume snapshot' "$BASS_TEST_LOG" | cut -d: -f1)"
  [ "$rw" -lt "$snap" ]
  [ "$(cat "$TOP/@/etc/which")" = "marker-11" ]
  ls -d "$TOP"/@bass-broken-* >/dev/null
  # the snapshot history moves into the new @ (it is what Limine lists)
  [ -d "$TOP/@/.snapshots/12" ]
  [ ! -e "$TOP"/@bass-broken-*/.snapshots ]
  # kernels on the boot partition are refreshed from the restored system
  assert_called "mount UUID=AAAA-BBBB $BASS_ROOT/run/bass/rescue/root/boot"
  assert_called "arch-chroot $BASS_ROOT/run/bass/rescue/root limine-update"
  [[ "$output" == *"Snapshot 11 is now the system"* ]]
}

@test "rescue set-default puts @ and its snapshot history back when the swap fails" {
  live
  echo "current" >"$TOP/@/etc/which"
  cat >"$FAKEBIN/mv" <<EOF
#!/usr/bin/env bash
# fail only the step that moves the restored copy into place
if [[ "\$1" == *@bass-restore-* && "\$2" == "$TOP/@" ]]; then exit 1; fi
exec /bin/mv "\$@"
EOF
  chmod +x "$FAKEBIN/mv"
  run "$BASS" rescue set-default 11
  [ "$status" -eq 1 ]
  [[ "$output" == *"old system was put back"* ]]
  [ "$(cat "$TOP/@/etc/which")" = "current" ]
  [ -d "$TOP/@/.snapshots/12" ]
  ! ls -d "$TOP"/@bass-broken-* 2>/dev/null || false
  ! grep -q '^btrfs subvolume set-default' "$BASS_TEST_LOG" || false
}

@test "rescue set-default rejects unknown or bad ids before touching the disk" {
  live
  for bad in 999 0 abc "1;id" ""; do
    run "$BASS" rescue set-default "$bad"
    [ "$status" -eq 2 ]
  done
  ! grep -qE '^btrfs subvolume (snapshot|set-default)' "$BASS_TEST_LOG" || false
}

@test "rescue --device picks that volume and rejects odd paths" {
  live
  run "$BASS" rescue list --device /dev/nvme0n1p2
  [ "$status" -eq 0 ]
  run "$BASS" rescue list --device '/dev/x;rm'
  [ "$status" -eq 2 ]
  run "$BASS" rescue list --device
  [ "$status" -eq 2 ]
}

@test "rescue falls back to a read-write discovery mount when read-only is refused" {
  live
  echo '32 -o ro,subvolid=5*' >"$FX/mount.rc"
  run "$BASS" rescue list
  [ "$status" -eq 0 ]
  assert_called "mount -o ro,subvolid=5 /dev/nvme0n1p2 $TOP"
  assert_called "mount -o subvolid=5 /dev/nvme0n1p2 $TOP"
  [[ "$output" == *"pacman -Syu"* ]]
}

@test "rescue chroot mounts @ and the boot partition, then opens a shell" {
  live
  run "$BASS" rescue chroot
  [ "$status" -eq 0 ]
  # btrfs refuses an rw mount of @ next to an ro top-level mount: remount first
  assert_called "mount -o remount,rw $TOP"
  rw="$(grep -n 'remount,rw' "$BASS_TEST_LOG" | cut -d: -f1)"
  at="$(grep -n 'subvol=@ ' "$BASS_TEST_LOG" | cut -d: -f1)"
  [ "$rw" -lt "$at" ]
  assert_called "mount -o subvol=@ /dev/nvme0n1p2 $BASS_ROOT/run/bass/rescue/root"
  assert_called "mount UUID=AAAA-BBBB $BASS_ROOT/run/bass/rescue/root/boot"
  assert_called "arch-chroot $BASS_ROOT/run/bass/rescue/root"
  assert_called "umount -R $BASS_ROOT/run/bass/rescue/root"
}

@test "rescue report prints the newest saved boot report" {
  live
  echo "old report" >"$TOP/@/var/lib/bass/reports/20261201-100000.txt"
  echo "BASS BOOT REPORT newest" >"$TOP/@/var/lib/bass/reports/20261212-180500.txt"
  run "$BASS" rescue report
  [ "$status" -eq 0 ]
  [[ "$output" == *"BASS BOOT REPORT newest"* ]]
  [[ "$output" != *"old report"* ]]
}

@test "rescue report with no saved report exits 3" {
  live
  run "$BASS" rescue report
  [ "$status" -eq 3 ]
}

@test "rescue is in the bass-root allow-list" {
  grep -qx '  rescue' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
}
