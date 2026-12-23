#!/usr/bin/env bash
# shellcheck disable=SC2034
# Bass 1.5 archiso profile. Build: ../build-iso.sh (local, podman) or the `iso`
# job in .github/workflows/packages.yml. Output: bass-1.5-x86_64.iso
iso_name="bass"
iso_label="BASS_1_5"
iso_publisher="Bass <https://github.com/WalmartCorpse/bass>"
iso_application="Bass 1.5 Live/Install"
iso_version="1.5"
# Calamares' unpackfs config (airootfs/etc/calamares/modules/unpackfs-bass.conf)
# reads /run/archiso/bootmnt/<install_dir>/...: keep the two in step.
install_dir="arch"
# UEFI only (the owner's B550I boots UEFI; Limine is installed for UEFI).
# 'uefi.systemd-boot' is current archiso's name for what the plan called
# 'uefi.systemd-boot.esp' + 'uefi.systemd-boot.eltorito' (both deprecated
# aliases of it since archiso 80).
bootmodes=('uefi.systemd-boot')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
# zstd: much faster to build than xz on CI and faster to read at boot.
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '15' '-b' '1M')
file_permissions=(
  ["/root"]="0:0:750"
  ["/root/customize_airootfs.sh"]="0:0:755"
  # /etc/polkit-1/rules.d keeps default modes: polkit wants root:polkitd 750,
  # and root:root 750 would hide the rules from polkitd.
  ["/etc/sudoers.d"]="0:0:750"
  ["/etc/sudoers.d/00-bass-live"]="0:0:440"
  ["/etc/calamares/bass/bass-prepare"]="0:0:755"
  ["/etc/calamares/bass/bass-post"]="0:0:755"
  ["/usr/local/bin/bass-install"]="0:0:755"
)
