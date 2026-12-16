# Installing Bass

## 1. Download the ISO

1. Open **https://github.com/WalmartCorpse/bass/actions** (signed in to GitHub).
2. Click the newest run with a **green check** on branch `bass-1.0`.
3. Scroll to **Artifacts** and download **bass-iso**. You get a .zip, about 4–6 GB.
4. Unzip it. Inside are `bass-1.2-x86_64.iso` and a `.sha256` file.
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
  sudo dd if=bass-1.2-x86_64.iso of=/dev/sdX bs=4M status=progress oflag=sync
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
   Everything you change lives in RAM (up to 75 % of it), so don't install games on the live stick.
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

- **Bass Boost** (max gaming performance): on by itself while a game that starts through Bass runs. By hand: **Meta+Shift+B** or the **Bass Boost** button next to the Control Center in the taskbar (`bass boost toggle`; also `bass boost on` / `bass boost off`). A popup shows on or off. (Plasma already uses Meta+B to switch power profiles.)
- **Controller:** click the **Bluetooth** icon in the taskbar, then *Add device*. Hold the PowerA's **pair** button until the lights flash, then pick it.
- **MangoHud FPS overlay:** press **Right Shift + F12** in a game. In Steam, add `mangohud %command%` to a game's launch options first.
- **Updates:** Control Center, Updates, *Update now*. A snapshot is taken automatically first.
- **Undo a bad update:** restart, choose an older **snapshot** in the boot menu, then run `sudo limine-snapper-restore` and confirm.
- **CurseForge (Minecraft):** not preinstalled. CurseForge only offers an always-changing "latest" download, so Bass can't check it the way it checks every other package. Use CurseForge's own AppImage instead:
  1. Download the Linux **AppImage** from curseforge.com (Download, Linux).
  2. Make a folder for it: `mkdir -p ~/Applications` and move `CurseForge.AppImage` there.
  3. Make it runnable: `chmod +x ~/Applications/CurseForge.AppImage`, then double-click it in Dolphin.
  4. CurseForge says "Install" buttons on its website and sign-in links only reach an AppImage if you also install **AppImageLauncher** (`paru -S appimagelauncher`). Without it, start downloads from inside the app.
  Minecraft: Java Edition is supported on Linux; Java comes with the app's modpacks.

## 8. New in Bass 1.1

Everything new is **off until you turn it on**, so nothing extra runs in the background. Each item works from a terminal and from the Control Center's **Extras** page.

- **Wallpaper Engine:** keep Wallpaper Engine installed in Steam (it only downloads your Workshop wallpapers). Run `bass wallpaper setup` once, then right-click the desktop, *Configure Desktop and Wallpaper*, Wallpaper type **Wallpaper Engine**, and pick one per monitor. It pauses in fullscreen games and while Bass Boost is on. If a wallpaper crashes the desktop, run `bass wallpaper reset` (from Yakuake/F12, or a TTY with Ctrl+Alt+F3).
  - **Which wallpapers look right:** in the Steam Workshop, filter by **Type: Video**. Video wallpapers play through mpv and always look right. **Scene** wallpapers are drawn by the plugin's own re-implementation of Wallpaper Engine (it runs on Vulkan), so some of them load oddly (for example, some pieces show up wrong). That is the plugin, not your PC or Steam. If a Scene wallpaper looks off, pick a Video one.
- **OBS:** open OBS: the **Bass** profile is ready (NVENC, 2560×1080, 60 fps). Recordings get six audio tracks: 1 stream mix, 2 game, 3 chat, 4 music, 5 system, 6 mic. If OBS was already set up, run `bass obs setup`.
- **Fan control:** by default your BIOS fan curves run the fans. `bass fan on` turns on CoolerControl (and the driver for your board's fan chip). Then:
  1. Open CoolerControl and make your fan curves.
  2. On its **Modes** page, save three Modes named **Quiet**, **Balanced** and **Performance** (each with its own curves).
  3. Run `bass fan link` (or the Control Center button). From then on **Bass Boost switches the fans to Performance** and back to Balanced when it's off (after 10 s, so the PC can cool down). Show Mode uses Performance too.
  `bass fan off` hands the fans back to the BIOS.
- **Boot sound and sound theme:** a short bass hit plays once after each boot. `bass sound boot off` silences it. To use your own sound: `bass sound set dialog-error ~/my-sound.ogg` (any event `bass sound check` lists); `bass sound reset` undoes it.
- **Bass sounds:** Bass Boost on/off, Show Mode, a game starting, a saved replay and Bass hearing a voice command each have a short sound of their own (`bass-boost-on`, `bass-boost-off`, `bass-show-mode`, `bass-game-start`, `bass-replay-saved`, `bass-voice-ok`). `bass sound check` plays every sound once, in turn, and shows which file each one comes from; swap any of them with `bass sound set` like above. `bass sound boot off` silences only the boot sound.
- **Webcam:** open **Cameractrls**, lock exposure, white balance, gain and focus, and pick the best resolution. To keep them after a reboot or replug: long-press preset **1** to save, then turn on *Start with Systemd*.
- **Mic options:** two layers, both optional.
  - On the GoXLR itself (no CPU cost): `bass audio mic goxlr Bass-Voice` (also `Bass-Natural`, `Bass-Broadcast`). They also appear in GoXLR Utility's mic profiles.
  - In software: `bass audio mic apply Bass-Mic-Clean` (noise removal; also `Bass-Mic-Voice`, `Bass-Mic-Broadcast`), then pick **Easy Effects Source** as the mic in the app that should use it. `bass audio mic off` turns it off.
- **Discord game status** ("Playing …", Proton games too): quit Vesktop, run `bass discord on`, start Vesktop. `bass discord off` hides it.
- **Startup apps:** only GoXLR Utility starts at login. `bass startup on steam` (also `vesktop`, `easyeffects`) adds one, started minimized; `bass startup off steam` removes it.
- **Cleanup:** once a month a notification says how much space could be freed. Nothing is deleted until you say yes: `bass clean run` asks about each item.

## 9. New in Bass 1.2

- **Free speed check first:** Control Center, **Speed & screens** (or `bass hw check`). It tells you if your RAM runs below its rated speed (XMP off) or Resizable BAR is off, with the exact BIOS steps for your board. Bass never changes the BIOS itself.
- **Game settings per game:** Control Center, **Games**. Pick a game, set what you want, **Save**, then **Use these settings in Steam** once (Steam must be closed). Or in a terminal: `bass game set <id> boost=1 args=-dx11`, then `bass game add <id>` (ids: `bass game list`).
  - *Launch options*, e.g. `-dx11`: DX11 is often faster than DX12 on NVIDIA.
  - *Ultrawide*: for games without 21:9, run them 16:9 in the middle, stretched, or forced to 2560×1080.
  - *Bass Boost while this game runs*: on when the game starts, off when it closes. On by default for every game since 1.3 (`bass game set <id> boost=0` turns it off for one game).
- **Every game through Bass at once:** quit Steam, then `bass game add --all`. Steam tools (Proton, Steam Linux Runtime) are skipped; run it again after installing new games.
- **Sound per game** (with Hear better on): each game gets the Bass 7.1, with competitive tuning (footsteps and callouts clearer) for competitive games such as CS2, Deadlock or Apex, and full sound for the rest. `bass game set <id> surround=0` plays a game in stereo, `sound=full` or `sound=competitive` overrides Bass's choice, and `bass game sound <id>` shows where a game's sound goes.
- **Game-start window:** the first time a game starts through Bass, a small window shows its sound (7.1 surround, competitive tuning as Bass picked it) and a few play options (FPS overlay, FPS cap, ultrawide; frame generation only for games without online anti-cheat). Press Enter or Play, or leave it: after 10 seconds (30 seconds after you last touched something) the game starts with what it shows. Closing the window starts the game too. Only Play or Enter with *Remember for this game* ticked (the default) saves your choice, and then the window does not come back for that game; frame generation only ever comes from a saved choice. You can change it later with `bass game set`, or `bass game reset <id>` to see the window again. `bass game prompt off` turns the window off for every game.
  - *FPS overlay*: MangoHud. In game, **Shift+F2** starts and stops a recording, and `bass game report` then shows average FPS, 1 % lows and stutters.
  - *Frame generation* (needs Lossless Scaling from Steam) and *Newest DLSS*: they hook into the game, so they are off everywhere until you turn them on for one game. Only use them in single-player games.
  - *Proton version*: then `bass game proton <id>` (Steam closed).
- **Hear better:** Control Center, Extras, *Hear better* (or `bass audio hear on`). Games get virtual 7.1 surround for your headphones (clearer footsteps), everything gets the HD 280 PRO correction, and Discord gets a voice-clarity lift. `bass audio hear off` puts sound back exactly as before. For a game "focus" sound, load the EasyEffects preset **Bass-Game-Focus**.
- **Instant replay:** in OBS, Start Replay Buffer (or `bass obs replay start`). `bass obs replay save` keeps the last 60 seconds. Tip: System Settings, Keyboard, Shortcuts, Add New, Command, `bass obs replay save`, and give it a key.
- **Quieter Show Mode:** `bass show power balanced` keeps Balanced fans while you program shows.
- **grandMA3** now runs in a sandbox: it only sees its own folder and `~/Shows`.
- **Sleep:** the NVIDIA settings for waking up without a black screen are on.
- **Ultrawide window tiles:** KDE already gives the 21:9 screen a 25/50/25 layout. Hold Shift while dragging a window to drop it into a tile; Meta+T changes the layout.
- **Updates for Bass itself:** see `docs/SIGNING.md` (a one-time key, about 5 minutes). After that, Control Center, Updates updates Bass too, no reinstall.

## 10. Ultrawide: smoothest and sharpest

For the MSI MAG301CR2 (2560×1080, 200 Hz, FreeSync Premium 48–200 Hz).

**On the monitor** (joystick under the screen):
- **Adaptive Sync / FreeSync: On.** Without it the PC cannot match the screen to your FPS.
- **Response Time: Fast.** Fastest usually leaves bright or dark trails on this VA panel; compare both and keep the cleaner one.
- **MPRT / Anti Motion Blur: Off.** It strobes the backlight and usually cannot run together with FreeSync.
- **Night Vision: Off** (Normal at most). **Sharpness:** default. Higher adds halos.
- **Cable: DisplayPort** (or USB-C). Over HDMI the MSI stops at 180 Hz.

**In Bass:**
- Control Center, **Speed & screens** (or `bass display status`) checks each screen: resolution, refresh rate, adaptive sync, primary screen, cable, scale and colour range, and says what to fix.
- **Use best screen settings** (or `bass display best`): native resolution at the highest refresh rate, adaptive sync on, ultrawide primary. A new install does this once at first login.
- **FPS cap:** Control Center, Games, *FPS cap* (or `bass game set <id> fps_cap=auto`). *Auto* caps 3 FPS under the refresh rate (197 on 200 Hz). With adaptive sync that is the smoothest, lowest-lag setup: no tearing and no V-Sync delay. Deadlock has it on by default. It uses MangoHud's limiter, so the overlay stays hidden unless you turn it on.

**In each game:**
- Display mode **Fullscreen** or **Borderless**, resolution **2560×1080**.
- **V-Sync off** in the game (adaptive sync plus the Bass FPS cap do its job without the lag). Turn **NVIDIA Reflex On** where offered.
- Sharpest picture: **DLAA**, or **DLSS Quality** if you need more FPS. Avoid FSR 1 / "resolution scale" below 100 %.
- No 21:9 in a game? Games page, *Ultrawide*: 16:9 in the middle (clean black bars) is the sharpest choice.

## Replacing the wallpaper plugin and joycond built by hand

The Wallpaper Engine plugin and `joycond` on the PC were first built on the PC itself. To swap them for the CI-built ones:

1. Open the newest green run on branch `bass-1.0` (same page as step 1), scroll to **Artifacts** and download **bass-packages**.
2. Unzip it. Inside is `bass-packages.tar`; unpack that in a new folder: `mkdir pkgs && tar -C pkgs -xf bass-packages.tar`.
3. Install the two packages:
   ```
   sudo pacman -U pkgs/wallpaper-engine-kde-plugin-git-*.pkg.tar.zst pkgs/joycond-git-*.pkg.tar.zst
   ```
   They replace the hand-built ones (same package names).
4. Log out and back in (or run `bass wallpaper reset` first if a wallpaper misbehaves).

## 11. If something goes wrong

- **It won't boot:** the **Bass Boot Report** screen appears. Take a photo and send it to Claude. Press **3** for a repair terminal.
- **It stops very early and says "root account is locked":** the boot stopped before Bass started (in the initramfs). The Bass Boot Report is printed just above that line: take a photo and send it to Claude. To repair, boot the USB stick and run `bass rescue list` (or `bass rescue chroot`).
- **Black screen or no desktop at all:** boot the USB stick, open a terminal and run `bass rescue list`. Send Claude a photo.
- **Anything else:** photo or copy-paste the error and send it to Claude.

The full test list is in `docs/RELEASE-CHECKS.md` in the repo.
