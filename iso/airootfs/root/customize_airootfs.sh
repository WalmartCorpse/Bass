#!/usr/bin/env bash
# Runs once inside the image (chroot, network available) after the packages
# are installed, while mkarchiso builds the ISO. archiso marks this hook as
# deprecated but still runs it; it is the only place that runs inside the
# image with packages present.
set -euo pipefail

# Live user: autologin target, passwordless (live only; removed on install by
# Calamares' removeuser module). Root also has no password on the live system
# (as on Arch's own ISO), which lets the CI boot test log in on the serial
# console. The installer sets real passwords.
useradd -m -G wheel,audio,video,input -s /usr/bin/zsh -c "Bass Live" liveuser
passwd -d liveuser
passwd -d root

# Desktop icon for the installer + a short readme
desk=/home/liveuser/Desktop
install -d -o liveuser -g liveuser "$desk"
install -m 755 -o liveuser -g liveuser /usr/local/share/applications/bass-install.desktop "$desk/bass-install.desktop"
install -m 644 -o liveuser -g liveuser /usr/local/share/bass-live/README.txt "$desk/README.txt"

# Locale for the live session (the installer configures the installed one)
sed -i 's/^#\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen

# Zen Browser (Flatpak, system-wide): installed now so the offline install
# carries /var/lib/flatpak. Its policies (uBlock Origin) come from
# bass-settings' systemconfig extension directory.
flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
ok=0
for try in 1 2 3; do
  if flatpak install -y --noninteractive --system flathub app.zen_browser.zen; then
    ok=1
    break
  fi
  echo "flatpak install failed (try $try), retrying" >&2
  sleep 20
done
((ok)) || { echo "could not install Zen Browser from Flathub" >&2; exit 1; }

# Offline package for the installer: CachyOS swaps limine-entry-tool for
# limine-mkinitcpio-hook at install time (online); Bass installs offline, so
# keep the package files (and any dependency not in the image) here for
# bass-post. Needs a keyring only for this download; it is deleted again so
# the image never ships a pacman master key.
pacman-key --init
pacman-key --populate archlinux cachyos
install -d /opt/bass-offline
# (pacman 7's download sandbox may not work in the build chroot, and pacman
# cannot find the mount point of /opt/bass-offline there for its free-space
# check ("could not determine cachedir mount point"): turn both off for this
# one command.)
pacman --config <(sed -e '/^\[options\]/a DisableSandbox' -e '/^CheckSpace/d' /etc/pacman.conf) \
  -Syw --noconfirm --cachedir /opt/bass-offline limine-mkinitcpio-hook
rm -f /opt/bass-offline/*.sig
rm -rf /etc/pacman.d/gnupg /var/lib/pacman/sync
ls /opt/bass-offline/*.pkg.tar.zst

# First-boot "update" jobs (ldconfig, journal catalog, ...) run when /usr is
# newer than /etc/.updated. Every live boot is a first boot, so do the work
# here once and mark the image up to date (the CI boot test timed out while
# the live system was still rebuilding the linker cache).
ldconfig
journalctl --update-catalog || true
touch /etc/.updated /var/.updated
