#!/usr/bin/env bash
# install-replay.sh <disk> - CI only, runs as root on the live ISO (copied in
# over the serial console by qemu_serial.py). Calamares has no unattended
# mode, so this replays its exec sequence from
# iso/airootfs/etc/calamares/settings.conf with the same settings and the same
# Bass scripts, to test the installed result (snapshots, ntsync, boot):
#   partition@bass, mount@bass, unpackfs@bass, machineid, fstab, locale,
#   shellprocess@bass-prepare, initcpiocfg, initcpio, removeuser, users@bass,
#   bootloader@bass (what the CachyOS module does for Limine/UEFI),
#   shellprocess@bass-post, services-systemd@bass.
# It does NOT test the Calamares GUI. Wipes <disk>.
set -euo pipefail
disk="${1:?usage: install-replay.sh /dev/vdX}"
T=/mnt/bass-target
step() { printf '\n== %s\n' "$*"; }

step "partition@bass: GPT, 4 GiB ESP, Btrfs"
sgdisk --zap-all "$disk"
sgdisk -n1:0:+4G -t1:ef00 -c1:EFI -n2:0:0 -t2:8300 -c2:bass "$disk"
udevadm settle
p1="${disk}1" p2="${disk}2"
mkfs.fat -F32 -n EFI "$p1"
mkfs.btrfs -f -L bass "$p2"

step "mount@bass: subvolumes as in mount-bass.conf"
mkdir -p /mnt/bass-top "$T"
mount "$p2" /mnt/bass-top
for sv in @ @home @root @srv @cache @tmp @log; do btrfs subvolume create "/mnt/bass-top/$sv"; done
umount /mnt/bass-top
opts=noatime,compress=zstd:1
mount -o "subvol=/@,$opts" "$p2" "$T"
for pair in home:@home root:@root srv:@srv var/cache:@cache var/tmp:@tmp var/log:@log; do
  mkdir -p "$T/${pair%%:*}"
  mount -o "subvol=/${pair#*:},$opts" "$p2" "$T/${pair%%:*}"
done
mkdir -p "$T/boot"
mount -o umask=0077 "$p1" "$T/boot"

step "unpackfs@bass: live image + kernel"
unsquashfs -f -d "$T" /run/archiso/bootmnt/arch/x86_64/airootfs.sfs >/dev/null
cp /run/archiso/bootmnt/arch/boot/x86_64/vmlinuz-linux-cachyos "$T/boot/"

step "machineid, fstab, locale"
rm -f "$T/etc/machine-id"
arch-chroot "$T" systemd-machine-id-setup
# Calamares' fstab module writes subvol= only (no subvolid=), so a restored
# snapshot renamed to @ still mounts; genfstab adds subvolid=, drop it.
genfstab -U "$T" | sed -E 's/,subvolid=[0-9]+//' >"$T/etc/fstab"
sed -i 's/^#\(en_US.UTF-8 UTF-8\)/\1/' "$T/etc/locale.gen"
arch-chroot "$T" locale-gen
echo 'LANG=en_US.UTF-8' >"$T/etc/locale.conf"
echo 'KEYMAP=us' >"$T/etc/vconsole.conf"

step "shellprocess@bass-prepare"
arch-chroot "$T" /etc/calamares/bass/bass-prepare

step "initcpiocfg + initcpio"
# Exactly what CachyOS's initcpiocfg (src/modules/initcpiocfg/main.py) writes
# for an unencrypted Btrfs root with its config (useSystemdHook: true, remove
# kms, plymouth present, no fsck on Btrfs).
sed -i 's/^HOOKS=.*/HOOKS=(base systemd autodetect microcode modconf block keyboard sd-vconsole plymouth filesystems)/' "$T/etc/mkinitcpio.conf"
arch-chroot "$T" mkinitcpio -P

step "removeuser, users@bass"
arch-chroot "$T" userdel -r liveuser || true
arch-chroot "$T" useradd -m -G wheel -s /usr/bin/zsh tester
printf 'tester:bass-test\nroot:bass-test\n' | arch-chroot "$T" chpasswd
echo bass >"$T/etc/hostname"
echo '%wheel ALL=(ALL:ALL) ALL' >"$T/etc/sudoers.d/10-installer"
chmod 440 "$T/etc/sudoers.d/10-installer"

step "bootloader@bass (Limine, UEFI)"
uuid="$(blkid -s UUID -o value "$p2")"
mid="$(cat "$T/etc/machine-id")"
printf 'timeout: 5\ndefault_entry: 2\nremember_last_entry: yes\n\ncomment: machine-id=%s\n/+CachyOS\n' "$mid" >"$T/boot/limine.conf"
cat >"$T/etc/default/limine" <<EOF
ESP_PATH="/boot"
KERNEL_CMDLINE[default]+="quiet nowatchdog splash rw rootflags=subvol=/@ root=UUID=$uuid console=ttyS0,115200 console=tty0"
BOOT_ORDER="*, *lts, *fallback, Snapshots"
EOF
if ! arch-chroot "$T" limine-install; then
  arch-chroot "$T" limine-install --skip-uefi --fallback
  printf 'SKIP_UEFI=yes\nENABLE_LIMINE_FALLBACK=yes\n' >>"$T/etc/default/limine"
fi

step "shellprocess@bass-post"
arch-chroot "$T" /etc/calamares/bass/bass-post

step "check: snapshot overlay hook matches the initramfs type"
dropin="$T/etc/mkinitcpio.conf.d/10-limine-snapper-sync.conf"
if grep -qE '^HOOKS=\(.*\bsystemd\b' "$T/etc/mkinitcpio.conf"; then want=sd-btrfs-overlayfs; else want=btrfs-overlayfs; fi
grep -qx "HOOKS+=($want)" "$dropin" || { echo "expected HOOKS+=($want) in $dropin" >&2; cat "$dropin" >&2 || true; exit 1; }
# bass-post must rebuild the initramfs after writing the drop-in
[ -n "$(find "$T/boot" -name 'initramfs*' -newer "$dropin" -print -quit)" ] ||
  { echo "no initramfs on /boot is newer than $dropin (not rebuilt)" >&2; exit 1; }

step "check: the initramfs shows the Bass Boot Report (bass-report hook)"
img="$(find "$T/boot" -type f -name 'initramfs*' ! -name '*fallback*' -print -quit)"
[ -n "$img" ] || { echo "no initramfs image under $T/boot" >&2; exit 1; }
inside="$(arch-chroot "$T" lsinitcpio "${img#"$T"}")"
for f in etc/systemd/system/emergency.service.d/bass-report.conf etc/systemd/system/rescue.service.d/bass-report.conf \
  usr/bin/bass usr/lib/bass/report.sh usr/bin/bash usr/bin/systemctl; do
  grep -qx "$f" <<<"$inside" || { echo "$f is not in $img" >&2; exit 1; }
done

step "services-systemd@bass"
arch-chroot "$T" systemctl enable NetworkManager bluetooth fstrim.timer systemd-timesyncd || true

step "result"
cat "$T/boot/limine.conf"
ls -la "$T/boot"
umount -R "$T"
echo "replay install done"
