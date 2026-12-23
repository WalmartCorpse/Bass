# Bass ISO (archiso profile)

Builds `bass-1.5-x86_64.iso`: a live USB that boots into Plasma as `liveuser`
(no password) so Bass can be tried first, with an **Install Bass** icon on the
desktop (Calamares). The USB stick doubles as the rescue drive (`bass rescue`).

## Before you install

- **Secure Boot must be OFF** in the firmware (BIOS) to boot the live USB: the
  ISO is not signed with keys your PC trusts. Bass's own Secure Boot (sbctl,
  Bass keys + Microsoft keys) is set up after installing with
  `bass security secureboot-setup`.
- **Check the target drive.** "Erase disk" is preselected, on the first disk
  Calamares lists. On the partition page, and again on the summary page, check
  the drive's model and size before clicking Install: everything on that drive
  is deleted.

## Building

- **CI:** the `iso` job in `.github/workflows/packages.yml` (after `build`, same
  run, not on pull requests). It downloads the run's `bass-packages` artifact,
  runs `scripts/ci-iso-job.sh` in a privileged `archlinux` container, boots the
  result with `tests/iso/smoke.sh`, and uploads the **`bass-iso`** workflow
  artifact (ISO + `.sha256`, kept 14 days). Not a release asset: GitHub release
  assets are limited to 2 GiB and the ISO is larger.
- **Locally (Nobara):** `./build-iso.sh` (podman; see its header). Output in `out/`.

## Where packages come from

- **While building:** `iso/pacman.conf` = CachyOS x86-64-v3 repos, then a local
  `[bass]` repo at `file:///srv/bass-repo` made from the `bass-packages`
  artifact, then Arch. That local repo uses `SigLevel = Optional TrustAll`
  because the packages are not signed yet; it exists only inside the build
  container.
- **On the live and installed system:** `airootfs/etc/pacman.conf` = CachyOS v3
  repos + Arch (core, extra, multilib). The `[bass]` entry for the GitHub
  release repo is there but **commented out** ("enable once signed packages are
  published"): until the `BASS_SIGNING_KEY` secret exists nothing is published,
  so `bass-*` and the mirrored AUR apps (goxlr-utility, vesktop, ...) are
  updated by installing a newer Bass ISO, not by `pacman -Syu`. CachyOS/Arch
  packages update normally.

## How the install works (offline)

Calamares (CachyOS's fork with the Limine module, built by Bass as
`bass-calamares` so it links the kpmcore in the image) copies
the live image to the disk (`unpackfs`): the live image *is* the installed
system. Config: `airootfs/etc/calamares/` (based on CachyOS's
`settings_offline.conf`; Bass-specific module configs are instances named
`*-bass*.conf` because the package owns `/etc/calamares/modules/<module>.conf`).

1. Welcome, location, keyboard, **partition** (Erase disk preselected, labelled
   by Calamares "This will delete all data currently present on the selected
   storage device"; Btrfs; encryption checkbox off by default), users (zsh, no
   autologin), summary.
2. `bass-prepare` (after the copy): removes the live-only bits (passwordless
   sudo/polkit, SDDM autologin, tmpfs keyring units, archiso initramfs config,
   installer launcher) and makes a fresh pacman keyring.
3. initramfs, users, Limine bootloader (`splash` comes with plymouth).
4. `bass-post`: removes Calamares and the archiso hooks, swaps
   `limine-entry-tool` for `limine-mkinitcpio-hook` (package files kept in
   `/opt/bass-offline` at build time, as CachyOS does online), sets up snapper
   and limine-snapper-sync, applies Bass's systemd presets (only Bass's units,
   never `preset-all`), adds the LSM list (`bass-root kernel-lsm`), runs
   `limine-update`, takes a "Bass installed" snapshot.

Zen Browser (Flatpak) is installed into the image at build time
(`airootfs/root/customize_airootfs.sh`), so the offline install carries it;
`bass-post` installs it only if it is missing and the network is up.

## Disk layout

GPT, 4 GiB FAT32 ESP on `/boot` (Limine keeps each snapshot's kernel there),
Btrfs with CachyOS's subvolumes `@ @home @root @srv @cache @tmp @log`. Snapshots
live in snapper's default nested `@/.snapshots`, not a separate `@snapshots`:
that is what limine-snapper-sync's defaults and `limine-snapper-restore` (Bass's
rollback tool) expect, and a separate `@snapshots` makes restoring `/` harder.

## Rescue

Boot the stick, open Konsole: `bass rescue` lists the installed system's
snapshots; `bass rescue set-default <id>` makes a copy of that snapshot the new
`@` (old one kept as `@bass-broken-<time>`) and refreshes the kernel on `/boot`;
`bass rescue chroot` opens a root shell in the installed system;
`bass rescue report` prints the last saved boot report.
If the installed system is encrypted, unlock it first
(`sudo cryptsetup open /dev/nvme0n1p2 bassroot`) and pass the opened device:
`bass rescue list --device /dev/mapper/bassroot`.
