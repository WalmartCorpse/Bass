# Installing Bass 1.0

## 1. Download the ISO

1. Open **https://github.com/WalmartCorpse/bass/actions** (signed in to GitHub).
2. Click the newest run with a **green check** on branch `bass-1.0`.
3. Scroll to **Artifacts** and download **bass-iso**. You get a .zip, about 4–6 GB.
4. Unzip it. Inside are `bass-1.0-x86_64.iso` and a `.sha256` file.
5. Optional check, on Nobara, in the folder you unzipped to:
   ```
   sha256sum -c *.sha256
   ```
   It should say `OK`.

If there's no green run yet, the build is still going or failed. Check back later, or send Claude a screenshot of the run.

## 2. Make the USB stick

You need a USB stick of **8 GB or more**. Everything on it gets erased.

- **Easiest:** use **Fedora Media Writer** or **balenaEtcher**. Pick "custom image", choose the .iso, pick the USB stick, and write it.
- **Terminal (Nobara):** find the stick with `lsblk`. Be sure: it's the one the size of your USB stick. Then run:
  ```
  sudo dd if=bass-1.0-x86_64.iso of=/dev/sdX bs=4M status=progress oflag=sync
  ```
  Replace `sdX` with the stick, e.g. `sdb`. **Never** use your main drive here.

## 3. BIOS settings (Gigabyte B550I AORUS PRO AX)

Press **Delete** while the PC starts to open the BIOS.

- **Secure Boot: OFF.** Go to Boot, then Secure Boot, then Disabled. The live USB isn't signed. You can set up Bass's own Secure Boot later; it's optional.
- **CSM: Disabled** (UEFI only). It's usually already like this.
- Save and exit (F10).

## 4. Try it first (live USB, nothing installed)

1. Plug in the stick and start the PC. Press **F12** for the boot menu and pick the **UEFI** entry for the USB stick.
2. Choose **Bass** in the menu. It boots straight to the desktop with no password.
3. Try things: Ethernet, both monitors, GoXLR sound, open Steam and Zen. Nothing is saved to your drive.
4. Quick checks in a terminal (Konsole, or press F12 for the drop-down one):
   ```
   bass version
   bass net status
   bass audio status
   ```

## 5. Install

**This erases the drive you pick.** You said there's nothing important on Nobara, but double-check anyway.

1. On the live desktop, double-click **Install Bass**.
2. Pick your language, time zone and keyboard.
3. **Partitions:** choose **Erase disk**. Bass chooses Btrfs and the right layout for you.
   - **Check the drive name and size.** It must be your main SSD, not the USB stick.
   - Leave **encryption** unchecked unless you want it. It slightly slows game loading.
4. **Users:** your name, username and password. Keep "use the same password for admin" ticked.
5. **Summary:** check the drive **one more time**, then click **Install**.
6. When it's done, click **Restart** and pull out the USB stick when the screen goes dark.

## 6. First boot

1. You'll see the Bass boot logo, then the login screen. Log in.
2. The **Welcome** app opens once. It walks you through:
   - **Display:** your MSI should be 2560×1080 and the main screen.
   - **Steam:** sign in.
   - **Discord (Vesktop):** sign in. Nitro works.
   - **GoXLR:** check that it shows "connected".
   - **Backups:** skip until your drive arrives, then run `bass backup set /path/to/drive` in a terminal.
   - **grandMA3:** optional. Pick the MA3 installer .exe you downloaded from MA Lighting.
3. In Steam: Settings, Compatibility, and check **Proton-GE** is the default. Bass sets it the first time you log in; if not, pick it there.

## 7. Everyday stuff

- **Bass Boost** (max gaming performance): `bass boost on` / `bass boost off`, or use the **Control Center** pinned in the taskbar.
- **Controller:** click the **Bluetooth** icon in the taskbar, then *Add device*. Hold the PowerA's **pair** button until the lights flash, then pick it.
- **MangoHud FPS overlay:** press **Right Shift + F12** in a game. In Steam, add `mangohud %command%` to a game's launch options first.
- **Updates:** Control Center, Updates, *Update now*. A snapshot is taken automatically first.
- **Undo a bad update:** restart, choose an older **snapshot** in the boot menu, then run `sudo limine-snapper-restore` and confirm.
- **CurseForge (Minecraft):** not preinstalled in 1.0 because the package is broken upstream. Download the official Linux AppImage from curseforge.com for now.

## 8. If something goes wrong

- **It won't boot:** the **Bass Boot Report** screen appears. Take a photo and send it to Claude. Press **3** for a repair terminal.
- **Black screen or no desktop at all:** boot the USB stick, open a terminal and run `bass rescue list`. Send Claude a photo.
- **Anything else:** photo or copy-paste the error and send it to Claude.

The full test list is in `docs/RELEASE-CHECKS.md` in the repo.
