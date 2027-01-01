#!/usr/bin/env bash
# check-meta.sh <PKGBUILD>
# Text-only check of the bass-meta PKGBUILD: every required dependency must be
# listed, and no banned package may appear. Prints problems, exits 1 if any.
# (Whether each name exists in the repos is checked in CI, not here.)
set -u

required=(
  cachyos-settings   linux-cachyos linux-cachyos-nvidia-open nvidia-utils lib32-nvidia-utils
  plasma-meta sddm konsole yakuake zsh dolphin ark steam vesktop spotify-launcher wine-staging winetricks
  proton-ge-custom protonup-qt mangohud gamemode gamescope easyeffects obs-studio lsfg-vk
  goxlr-utility goxlr-utility-ui grimoire-bin snapper snap-pac wallpaper-engine-kde-plugin-captsilver
  limine limine-snapper-sync sbctl firewalld apparmor restic flatpak paru
  linux-firmware bluez bluez-utils joycond-git steam-devices qrencode pyside6
  coolercontrol coolercontrold it87-dkms-git dkms linux-cachyos-headers lm_sensors cameractrls
  python-vosk bass-voice-model
  bass-hrtf
  scx-scheds piper libratbag tailscale android-tools android-udev ryzen_smu-dkms-git
  bass-cli bass-settings bass-branding bass-controlcenter bass-welcome
)
# CurseForge is not packaged: upstream only serves an unversioned download
# whose checksum cannot be pinned; docs/INSTALL.md explains the AppImage.
banned_exact=(sober overwolf yabridge)

if [ $# -ne 1 ] || [ ! -r "$1" ]; then
  echo "usage: check-meta.sh <PKGBUILD>" >&2
  exit 2
fi

# Extract the words inside depends=( ... ), ignoring comments and quotes.
deps=$(sed 's/#.*$//' "$1" | awk '
  /^depends=\(/ { inblock=1 }
  inblock { print }
  inblock && /\)/ { exit }
' | sed -e 's/^depends=(//' -e 's/)//' | tr -d "\"'" | tr -s '[:space:]' '\n' | sed '/^$/d')

fail=0
for r in "${required[@]}"; do
  if ! grep -qxF -- "$r" <<<"$deps"; then
    echo "missing required dependency: $r"
    fail=1
  fi
done

while IFS= read -r d; do
  [ -n "$d" ] || continue
  for b in "${banned_exact[@]}"; do
    if [ "$d" = "$b" ]; then echo "banned package: $d"; fail=1; fi
  done
  case "$d" in
    *nvidia*dkms*) echo "banned package (NVIDIA DKMS): $d"; fail=1 ;;
  esac
done <<<"$deps"

exit "$fail"
