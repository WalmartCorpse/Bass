# Bass 1.3 release checks (on the real PC)

Do these in order, on your own PC. Tick each box as you go.

**If anything fails:** take a photo of the screen, or copy the command output, and send it to Claude. Don't try to fix it first. Write down which item number it was (for example "D4").

**Don't tag v1.3 until everything in A to E passes** (or each failure has been fixed). Section F is optional and goes last.

Before you start, have these ready:

- The Bass USB stick, and a phone or camera for photos.
- The Ethernet cable plugged in.
- Both monitors plugged in: MSI MAG301CR2 on DisplayPort (primary), Philips 221V8LB.
- GoXLR Mini plugged in, headphones in the GoXLR.
- The PowerA controller nearby (don't pair it yet).

---

## A. Live USB boot

Boot the PC from the USB stick (BIOS boot menu), pick the Bass live entry.

- [ ] **A1. It boots to a desktop.**
  Pass: you reach the KDE desktop with no error screen.
  Fail: photo of where it stopped.
- [ ] **A2. Both monitors work at full resolution.**
  Pass: the MSI is 2560x1080 and is the primary (panel and Welcome show on it); the Philips is 1920x1080. Check in System Settings, Display.
  ```
  kscreen-doctor -o
  ```
  Fail: copy the output.
- [ ] **A3. Ethernet is up at full speed.**
  ```
  bass net status
  ```
  Pass: shows 1000 Mb/s or more and no speed warning.
- [ ] **A4. The GoXLR is detected.**
  ```
  bass audio status
  ```
  Pass: it says the GoXLR is connected. You hear sound in the headphones when you play something.
- [ ] **A5. The USB's rescue tool is there.** (Used later in E4.)
  ```
  bass rescue list
  ```
  Pass: it runs. It may say it found no installed Bass yet, which is fine on a fresh PC.

---

## Before B (recommended). Try the install in a virtual machine first

A full Calamares install in a UEFI VM finds installer problems without risking your disk. On Nobara:

1. Open virt-manager, make a new VM from the Bass ISO.
2. Use **UEFI firmware (OVMF)** (Customize before install, Overview, Firmware: UEFI x86_64) and a **40 GB** disk.
3. Boot the live ISO and run the whole install (B1 to B3 below, in the VM).
4. Reboot the VM and boot the installed system.

Pass: the install finishes with no error, and the installed system reaches the login screen and the desktop. Fail: photo of the error. Fix before you touch the real PC.

---

## B. Install

- [ ] **B1. Start the installer** from the desktop icon. The Calamares window looks like Bass (Bass name and branding).
- [ ] **B2. Install to the whole disk with Btrfs.** Choose the disk you want to wipe, and double-check it's the right one.
- [ ] **B3. The install finishes with no error.** Pass: the "All done" screen. Fail: photo of the error and anything in the log it offers.
- [ ] **B4. Reboot, remove the USB stick when asked.** Pass: you see the Limine boot menu (or it goes straight to Bass), then the Bass boot splash, then the login screen.

---

## C. First boot and Welcome

Log in.

- [ ] **C1. The Welcome app opens by itself, once.** Pass: it opens on the first login and does not come back after you finish it (log out and in to check).
- [ ] **C2. Go through every Welcome step.** The steps are: intro, display, Steam, Discord, GoXLR, backup, MA3, done. Pass: each step opens without an error and you can move on. Photo any step that looks wrong.
- [ ] **C3. uBlock Origin in Zen.** The Welcome step opens uBlock Origin's page in Zen and you click **Add**. (In 1.0 this is one click at first boot, not preinstalled.) Pass: uBlock's icon shows in Zen's toolbar afterward.
- [ ] **C4. The desktop and system look right.**
  ```
  cat /etc/os-release | head -5
  ```
  Pass: `NAME="Bass"`, `ID=bass`, and `PRETTY_NAME="Bass 1.3"`.
- [ ] **C5. The GPU is set up correctly (NVIDIA early KMS).**
  ```
  cat /sys/module/nvidia_drm/parameters/modeset
  nvidia-smi
  ```
  Pass: the first prints `Y`, and `nvidia-smi` lists the RTX 4070.
  Fail: copy both outputs. (Black screen at boot or a stuck splash also counts, so photo it.)
- [ ] **C6. NTSYNC is loaded.**
  ```
  lsmod | grep ntsync
  ```
  Pass: a line shows up.
- [ ] **C7. Security status looks sane.**
  ```
  bass security status
  ```
  Pass: firewall and AppArmor show on. (Secure Boot will say off until section F.)

---

## D. Daily-use checks

### D1. Games

Install the games in Steam first. Steam's native Linux client is already installed. Use Proton-GE (ProtonUp-Qt) if a game needs it.

- [ ] **D1a. One DirectX 11 game runs.** Pass: reaches gameplay, no crash, sound plays, frame rate feels normal.
- [ ] **D1b. One DirectX 12 game runs.** Same pass condition.
- [ ] **D1c. Deadlock runs with Grimoire mods.** Open Grimoire, install a mod, start Deadlock. Pass: the game starts and the mod shows in-game. (No game files are changed by Bass.)
- [ ] **D1d. Minecraft via CurseForge.**
  Note: **CurseForge is not preinstalled.** Upstream only offers an always-changing download that can't be checked, so Bass uses CurseForge's official Linux AppImage (steps in `docs/INSTALL.md`).
  Pass: the AppImage opens and you can launch a Minecraft instance. Record the result either way.
- [ ] **D1e. Controller pairs on demand.** (Bluetooth is enabled at boot; `joycond` is deliberately not.)
  1. Click the Bluetooth icon in the KDE tray (the applet). Bluetooth is already running (`systemctl is-enabled bluetooth` says enabled).
  2. Put the PowerA controller in pairing mode and pair it.
  3. Open Steam, Settings, Controller.
  Pass: it connects, and the buttons map Nintendo-style in Steam (A/B and X/Y in their Switch positions). Test every button and both sticks.
  If the PowerA turns out to be a Joy-Con style pair, start `joycond` by hand:
  ```
  sudo systemctl start joycond
  ```

### D2. Audio routing (GoXLR)

Start a game (or just Steam), Vesktop, and Zen playing some sound, then:

- [ ] **D2a. Check the links.**
  ```
  pw-link -l
  ```
  Pass:
  - Steam and the game go to **Line1 (Game)**
  - Vesktop goes to **Headphones (Chat)**
  - Zen goes to **Speaker (System)**
  Also listen: game sound is on the Game fader, Discord is on the Chat fader, browser sound is on the System fader.
  Fail: copy the full `pw-link -l` output, and say which app landed on which output.
- [ ] **D2b. Buffer presets work.**
  ```
  bass audio buffers low
  bass audio buffers safe
  ```
  Pass: both succeed with no audio dropouts after each change.
- [ ] **D2c. Unplug test.** Unplug the GoXLR, then run `bass audio status`.
  Pass: it says `goxlr: not connected`, and audio still works on another output (monitor speakers or similar). Plug it back in afterward.

### D3. Discord and the browser

- [ ] **D3a. Vesktop opens and you can log in,** and your voice call has sound in both directions through the GoXLR.
- [ ] **D3b. Discord game status works.** Start a game; your Discord status shows "Playing ...". (This is why Vesktop is native and not Flatpak.)
- [ ] **D3c. Zen opens, and uBlock works.** Pass: open a site that normally has ads. The uBlock icon shows a count.

### D4. Displays

- [ ] **D4a. Both monitors at native resolution.** MSI at 2560x1080, Philips at 1920x1080 (re-check after install).
  ```
  kscreen-doctor -o
  ```
  Also check the MSI is the primary monitor. If the Philips is the primary instead, photo System Settings, Display.
- [ ] **D4b. VRR works on the MSI.** In System Settings, Display, the MSI's Adaptive Sync should be on (Automatic or Always). Pass: it stays on after a reboot, and a game doesn't tear. The Control Center's display page also shows the VRR line.

### D5. Network

- [ ] **D5a. Link speed and EEE.**
  ```
  bass net status
  ```
  Pass: `eee: false` and the speed is 1000 Mb/s or more.
  Fail: copy the output and also:
  ```
  ethtool --show-eee <your-interface>
  journalctl -u NetworkManager-dispatcher
  ```
- [ ] **D5b. DNS goes through the secure resolver.**
  ```
  ls -l /etc/resolv.conf
  resolvectl status
  ```
  Pass: `/etc/resolv.conf` points at `/run/systemd/resolve/stub-resolv.conf`, and `resolvectl status` lists the Cloudflare (1.1.1.1) and Quad9 (9.9.9.9) servers.

### D6. Bass Boost

- [ ] **D6a. On and off.**
  ```
  bass boost on
  bass boost status
  bass boost off
  bass boost status
  ```
  Pass: status says on, then off, with no errors.
- [ ] **D6b. It comes back off after a reboot.** Turn Boost on, then reboot without turning it off.
  ```
  bass boost status
  ```
  Pass: off after you log in.
- [ ] **D6c. `bass boost off` works when Boost is already off.** Pass: exit with no error.

### D7. Show Mode and grandMA3

You need the grandMA3 onPC 2.4.2.2 installer `.exe` for this. The result is recorded either way: "doesn't run" is useful information, not a blocker.

- [ ] **D7a. Show Mode turns on.**
  ```
  bass show on
  systemd-inhibit --list
  ```
  Pass: the list has a Bass "Show Mode" sleep/idle block.
- [ ] **D7b. No notification popups.**
  ```
  notify-send test
  ```
  Pass: nothing pops up on screen.
  Fail: copy `journalctl --user -b` output near that time.
- [ ] **D7c. The screen stays on and doesn't lock** past your normal idle time. (Leave it alone for a bit longer than your idle setting.)
- [ ] **D7d. Show Mode turns off cleanly.**
  ```
  bass show off
  systemd-inhibit --list
  ps aux | grep -E "kde-inhibit|bass-show-hold|sleep infinity" | grep -v grep
  ```
  Pass: the block is gone and the `ps` command prints nothing.
- [ ] **D7e. Log out and back in without rebooting** (with Show Mode on first).
  ```
  bass show status
  ```
  Pass: says off. Then `bass ma3 launch` turns it on again.
- [ ] **D7f. MA3 install helper.**
  ```
  bass ma3 install /path/to/grandMA3_onPC_2.4.2.2.exe
  ls -l ~/.local/share/bass/ma3/dosdevices
  ls -l ~/.local/share/bass/ma3/drive_c/users/*/
  bass ma3 status
  ```
  Pass: the installer runs, `dosdevices` has **no** `z:`, and the folders under `drive_c/users/*/` are real folders (not links to your home).
  Record: where the real MA3 program ended up. We look for `grandMA3.exe`, and if it's elsewhere, tell Claude the path. Also record if MA3 asked for something the setup list missed.
- [ ] **D7g. MA3 launches.**
  ```
  bass ma3 launch
  ```
  Pass: grandMA3 onPC opens (or you record what it said). Then re-check the `dosdevices` and `drive_c/users` pass conditions from D7f.

### D8. Backups

Do this once the backup drive arrives.

- [ ] **D8a. Before the drive is plugged in.**
  ```
  bass backup run
  bass backup status
  ```
  Pass: `run` exits fine and says the destination is not available. No error popup. Status doesn't claim a success.
- [ ] **D8b. Set up the drive.** Use the Welcome backup step or the Control Center. If you use the terminal, run `bass backup set` yourself in a terminal (it prints the password, so keep the screen private and save the password somewhere safe).
- [ ] **D8c. First backup runs.**
  ```
  bass backup run
  bass backup status
  ```
  Pass: status shows a recent success.
- [ ] **D8d. Steam game installs are skipped** and the backup is not too big (check the size looks reasonable).
- [ ] **D8e. Backups don't run while Boost is on.** Turn Boost on and run `bass backup run`. Pass: it refuses or waits, with no error popup. Then turn Boost off.

### D9. Sleep and wake

- [ ] **D9a. Sleep then wake.** Menu, Leave, Sleep. Wait 30 seconds, press a key or move the mouse.
  Pass: both monitors come back, no black screen, the GoXLR works, and a running game or app is still there.
  Fail: describe what you see (black screen? one monitor only?) and photo it. Then `journalctl -b -1 -g nvidia` or `journalctl -b -g suspend` output, if you had to reboot.
- [ ] **D9b. Do it twice,** once from idle and once with a game running in the background.

---

### D10. Bass 1.1 extras

- [ ] **D10a. Wallpaper Engine.** `bass wallpaper setup`, pick a video and a scene wallpaper on each monitor. Pass: they play; start a fullscreen game and `bass boost on`: the wallpaper pauses (GPU use drops). `bass wallpaper reset` brings back the Bass image.
- [ ] **D10b. OBS.** Open OBS, Profile **Bass**. Record 30 s of a game with Discord and music playing. Pass: encoder is NVENC, no FPS loss you can feel, the .mkv has 6 audio tracks (check in a video player or `ffprobe`), each with the right GoXLR channel.
- [ ] **D10c. Fans.** `bass fan on`, then `sensors`. Pass: an `it8688` section with fan speeds shows; CoolerControl lists the motherboard fans and the GPU. Make a curve and hear it change. Save Modes Quiet, Balanced, Performance, run `bass fan link`, then `bass boost on`: CoolerControl shows Performance active and the fans speed up; `bass boost off`: back to Balanced about 10 s later. `bass fan off`: fans go back to the BIOS curve. Record if it87 fails to load (photo of `sudo dmesg | grep it87`).
- [ ] **D10d. Boot sound and sounds.** Reboot: the bass hit plays once at the desktop. Log out and in: no sound. Plug in a USB stick: a "device added" sound. `bass sound boot off`, reboot: silence.
- [ ] **D10e. Webcam.** Cameractrls: lock exposure and white balance, save preset 1, turn on *Start with Systemd*, unplug and replug the webcam. Pass: the settings come back.
- [ ] **D10f. Mic options.** `bass audio mic goxlr Bass-Voice`: GoXLR Utility shows the profile and the mic sounds right. `bass audio mic apply Bass-Mic-Clean`, pick **Easy Effects Source** in Discord: background noise is gone. `bass audio mic off`.
- [ ] **D10g. Discord game status.** Quit Vesktop, `bass discord on`, start Vesktop and a Proton game. Pass: Discord shows "Playing ...".
- [ ] **D10h. Startup apps.** `bass startup on steam`, log out and in. Pass: Steam is in the tray, no window. `bass startup off steam`.
- [ ] **D10i. Cleanup asks first.** `bass clean check`, then `bass clean run` and answer **n** to everything. Pass: nothing was deleted (`bass clean check` shows the same numbers).

### D11. Bass 1.2

- [ ] **D11a. Speed check.** `bass hw check`. Pass: RAM speed matches your kit's sticker (after XMP), Resizable BAR on.
- [ ] **D11b. Game profile.** In Control Center > Games pick Deadlock, Save, Use in Steam (Steam closed), start it. Pass: Bass Boost turns on while it runs (`bass boost status`) and off after you quit.
- [ ] **D11c. DX11 + ultrawide.** A DX12 game with `-dx11` in Launch options starts in DX11; a 16:9-only game with Ultrawide "16:9 in the middle" shows black bars left and right, not stretched.
- [ ] **D11d. Stutter report.** MangoHud on, Shift+F2 for a minute of play, Shift+F2, then `bass game report`.
- [ ] **D11e. Frame generation** (only if you own Lossless Scaling, single-player game): turn it on for that game. Pass: MangoHud FPS roughly doubles. Record the result either way.
- [ ] **D11f. Hear better.** `bass audio hear on`, start a game: it offers 7.1 / surround in its audio settings; footsteps move around your head. Discord voices clear. `bass audio hear off`: sound as before (D2 routing still right).
- [ ] **D11g. Instant replay.** OBS open, `bass obs replay start`, play 1 min, `bass obs replay save`. Pass: a file in ~/Videos.
- [ ] **D11h. Sleep and wake** with a game open: no black screen, game still runs (repeat D9).
- [ ] **D11i. MA3 sandbox.** `bass ma3 launch`. Pass: MA3 starts; its file dialogs show only S: (Shows) and C:.

### D12. Ultrawide

- [ ] **D12a. Screens at their best.** `bass display status`. Pass: the MSI says 2560x1080 @ 200 Hz, adaptive sync automatic, primary, and "All screens are at their best settings" (else `bass display best`, then check again).
- [ ] **D12c. Fastest mode.** Start a Proton shooter through Bass with V-Sync on in its menu and MangoHud on: FPS goes above 200 (V-Sync is really off). Set the screen to 60 Hz first: it is at 200 Hz once the game runs. Switch "Allow tearing" off in System Settings > Display: `bass fastest status` says allowed while the game runs and off after it ends.
- [ ] **D12b. Adaptive sync works.** Monitor menu: FreeSync on. In a game with MangoHud on and no FPS cap, FPS between 60 and 190 shows no tearing; the monitor's refresh counter (OSD info) follows the FPS.
- [ ] **D12c. FPS cap.** Deadlock (FPS_CAP=auto) with MangoHud on: FPS stays at 197 or below and never tears.

### D13. Bass 1.3

Have ready: a friend in a Discord call (for D13j), the small speaker, CS2 or Deadlock installed, and grandMA3 installed (D7f).

- [ ] **D13a. Upgrade from 1.2** (only if you upgraded instead of installing the 1.3 ISO; steps in `docs/INSTALL.md`, section 10).
  ```
  bass version
  ```
  Pass: it says `Bass 1.3`. After a restart the new boot splash shows (if not: `sudo limine-mkinitcpio`, restart, and record that you needed it). The **Bass Boost** button sits right after the Control Center in the taskbar, and is still there (only once) after you log out and in a second time.
  If 7.1 was on in 1.2: before you log out, Control Center, **Sound** says "7.1 was updated for Bass 1.3: it switches over next time you log in". After logging out and in, that line is gone and D13g's sink check shows three lines.
- [ ] **D13b. Boot splash on both screens.** Restart. Pass: the Bass logo and the moving sound-wave bars are in the middle of the MSI (2560x1080) and in the middle of the Philips (1920x1080), not cut off or squashed.
- [ ] **D13c. Boot report from the initramfs.** Restart. In the Limine menu press `e` on the Bass entry, change `root=` to something wrong (for example add `x` to the end of the UUID), and boot it once (nothing is saved).
  Pass: just above "root account is locked" the **Bass Boot Report** is printed. Take a photo. Restart normally: everything is back.
- [ ] **D13d. Login, lock and start-up screens.** Pass: the login screen shows the Bass background on both monitors; Meta+L shows the same picture on the lock screen on both monitors; after you log in, the Bass start-up screen (logo and wave) shows on both monitors for less than 2 seconds and fades out.
- [ ] **D13e. Icons.** Pass: the Control Center page list shows the purple Bass icons (Toggles, Games, Sound, ...), and the icon of the page you clicked stays visible on its highlighted row. Bass popups (Meta+Shift+B in D13h) show a Bass icon, and the "Save your show and close grandMA3 first" notification in D13k shows the purple Talk to Bass icon (also in the notification history in the tray).
- [ ] **D13f. Every sound.** Control Center, Extras, *Check sounds* (or `bass sound check`). Do it once on the HD 280 PRO and once on the small speaker.
  Pass: every sound plays, and the page says "Played all 20 sounds". The voice ding (`bass-voice-ok`, the last one) is audible on both, even on the small speaker.
- [ ] **D13g. 7.1 set up.** Control Center, **Sound**, *Set up 7.1*. Then:
  ```
  pactl list short sinks | grep -wE 'bass_hear_game(_comp|_stereo)?'
  journalctl --user -b -u pipewire | grep -iE "error|fail"
  ```
  Pass: the first prints exactly three lines (`bass_hear_game`, `bass_hear_game_comp`, `bass_hear_game_stereo`); the second prints nothing about `lsp`, `limiter` or `compressor`. Fail: copy both outputs.
  - **Same loudness:** play pink noise through the 7.1 and then the stereo path:
    ```
    old=$(pactl get-default-sink)
    pactl set-default-sink bass_hear_game;        speaker-test -t pink -c 2 -l 1
    pactl set-default-sink bass_hear_game_stereo; speaker-test -t pink -c 2 -l 1
    pactl set-default-sink "$old"
    ```
    Pass: both sound equally loud (watch the GoXLR Game meter: within about 1 dB).
  - **A game without its own Bass sound setting still gets the 7.1:** quit Steam, `bass game remove <id>` for one Proton game, start it from Steam, then:
    ```
    pactl list short sinks
    pactl list sink-inputs | grep -E "Sink:|application.name|bass.game.sound"
    ```
    Pass: the game's `Sink:` number is the number of `bass_hear_game` in the first list, and the game has no `bass.game.sound` line. Afterwards (Steam closed): `bass game add <id>`.
  - **Each kind of game goes to its own sink:** start CS2 (native), a Proton story game, and one game you set to 7.1 off (`bass game set <id> surround=0`), all at once, then:
    ```
    pactl list short sinks
    pactl list sink-inputs | grep -E "Sink:|application.name|bass.game.sound"
    ```
    Pass: each game shows its `bass.game.sound` line, and its `Sink:` number is the number of `bass_hear_game_comp` (CS2), `bass_hear_game` (the story game) and `bass_hear_game_stereo` (the surround=0 game) in the first list. If a native game's stream has **no** `bass.game.sound` line (the game talks to PipeWire directly through SDL), write down which game and tell Claude. The likely fix is to start that game with `SDL_AUDIODRIVER=pulseaudio` (or `SDL_AUDIO_DRIVER=pulseaudio`).
  - **Competitive versus full, by ear:** play CS2 or Deadlock (competitive tuning), then a story game (full sound). Pass: footsteps and callouts are clearly easier to hear in the competitive game; the story game sounds full and not thin. Nothing clips or pumps. Record what you hear.
- [ ] **D13h. Bass Boost.** Start a game through Bass. Pass: `bass boost status` says on while it runs, off after you quit. Then press **Meta+Shift+B** twice: a popup says Boost on, then off, with the boost sounds; the taskbar **Bass Boost** button does the same.
- [ ] **D13i. Game-start window.** Quit Steam, then Control Center, Games, *Put every game through Bass* (it lists how many games it added; with Steam open it must refuse). Start a game that has no Bass settings yet.
  Pass: the window appears in front with keyboard focus (pressing **Enter** starts the game). Start another new game and don't touch anything: it starts by itself after 10 seconds. With *Remember for this game* ticked and Play, the window does not come back for that game next time.
- [ ] **D13j. Talk to Bass: listening.**
  ```
  pacman -Q kwin
  pacman -Qo /etc/xdg/kwinrulesrc
  ```
  Pass: kwin is 6.8 or newer; the file belongs to `bass-settings` (no other package). Then tap **Meta+Z**: a "Listening..." popup shows. Ask your friend in Discord: they **cannot hear you** while it listens, and **can hear you again** right after.
- [ ] **D13k. Talk to Bass: the commands.**
  - Tap Meta+Z, say **"Bass, good night"**. Pass: a low ding, then the PC sleeps. Wake it (D9 still passes).
  - Start a fullscreen game. Tap Meta+Z, say **"Bass, kill frequency"**. Pass: the countdown window shows **on top of the game** and takes key presses; press any key: it stops and nothing shuts down. Do it again and click the window: it stops. Do it again and tap Meta+Z (the voice key): that is a key press too, so it stops by itself.
  - The spoken **"Bass, cancel"** is only the back-up for a window that could not take the keyboard, so it can't be tested by tapping Meta+Z while the window is up. Test the words on their own instead: in a terminal run `bass voice listen`, then say **"Bass, cancel"**. Pass: the terminal prints "Heard: Bass, cancel" and plays the ding, and `ls "$XDG_RUNTIME_DIR/bass/voice.cancel"` finds the file (then `rm` it). If a countdown window is up while you do this and it closes first because the terminal took the focus, that is expected: losing focus cancels it too.
  - Open grandMA3 with `bass ma3 launch`. Tap Meta+Z, say "Bass, kill frequency". Pass: "Save your show and close grandMA3 first", no countdown. Close MA3.
  - Save everything, then say "Bass, kill frequency" and let the countdown run out. Pass: Steam closes, then the PC shuts down normally.
  - Pass for all: the voice model knows the words:
    ```
    journalctl --user -b | grep "model cannot hear"
    ```
    prints nothing.
- [ ] **D13l. Owner questions** (no pass or fail, just tell Claude): Is it right that Boost switched on by a game makes **no** sound (only Meta+Shift+B and the button do)? Is it right that Show Mode plays a sound when it turns on but **not** when it turns off?

## E. Safety checks

These test the undo button and the crash report. Do them after D passes, so you have a good system to fall back to.

### E1. Update makes snapshots

- [ ] Run an update.
  ```
  sudo pacman -Syu
  bass snapshot list
  ```
  Pass: a "pre" and "post" snapshot pair shows up for the update (at most 10 are kept).

### E2. Boot an older snapshot

- [ ] Reboot. In the Limine menu, open the snapshots list and pick an older snapshot.
  Pass: it boots to a working desktop.
  Fail: photo of the screen.

### E3. Roll back

- [ ] From a booted snapshot (E2), restore it for good:
  ```
  sudo limine-snapper-restore
  ```
  Reboot.
  Pass: the PC boots into the restored system. (Do E3 on a system with nothing you'll miss. It really does roll things back.)

### E4. Forced boot failure shows the Boot Report

This test makes the boot fail on purpose, using a reversible change, then undoes it. Do it right after a good snapshot exists (E1 to E3), and keep the USB stick handy in case you need E5.

- [ ] **E4a. Make a snapshot, then break the boot.**
  ```
  bass snapshot create "release test"
  ```
  Add a mount that can't succeed. It has no `nofail`, so boot treats it as required (the UUID is made up and does not exist):
  ```
  echo 'UUID=00000000-dead-beef-0000-000000000000 /mnt/bass-e4 ext4 defaults 0 2' | sudo tee -a /etc/fstab
  sudo mkdir -p /mnt/bass-e4
  ```
  Reboot.
  Pass: boot fails and the **Bass Boot Report** appears on screen: large text, one screen, fewer than 15 error lines.
  (To check only the on-screen look without touching fstab, you can instead add `systemd.unit=emergency.target` to the kernel command line for one boot in the Limine menu, press `e` to edit.)
- [ ] **E4b. The photo is readable.** Take a photo of the report with your phone. Pass: you can read the text in the photo. The QR code is on the last page (press 4 for more pages); pass if your phone can read the QR too.
- [ ] **E4c. Option 3 gives a root shell.** Press 3. Pass: you get a terminal with a `#` prompt. Type `whoami` and it says `root`.
- [ ] **E4d. Option 1 shows the recovery steps.** Reboot into the failure again and press 1. Option 1 prints instructions; it does not recover by itself. Pass: it names the snapshot to go back to, and offers to reboot to the boot menu. Then follow it:
  1. Reboot, and in the Limine menu pick the snapshot entry it named ("release test" or the one just before it). Pass: that snapshot boots to a desktop (it has no bad fstab line).
  2. Make it permanent:
     ```
     sudo limine-snapper-restore
     ```
     Reboot. Pass: the PC boots normally.
  3. Clean up if the line is still there: remove the `UUID=00000000-dead-beef...` line from `/etc/fstab` (`sudo nano /etc/fstab`) and `sudo rmdir /mnt/bass-e4`.
- [ ] **E4e. Check no secrets in the report.** Look over the photo. Pass: no passwords, Wi-Fi keys or tokens are visible.

### E5. Rescue from the USB

- [ ] Boot the Bass USB again, open a terminal.
  ```
  bass rescue list
  ```
  Pass: it finds your installed Bass and lists its snapshots.
  ```
  bass rescue report
  ```
  Pass: it prints the newest boot report from E4. (Don't run `set-default` or `chroot` unless you want to practice. `chroot` is a safe read-only look around if you do.)

---

## F. Secure Boot (optional, do it last)

**Only do this after A to E all pass.** If you're not sure, skip it. Bass works without Secure Boot.

- [ ] **F1. Put the BIOS in Setup Mode.** In the Gigabyte BIOS, Secure Boot, set the mode to Custom and clear the keys (or "Reset to Setup Mode"). Boot back into Bass.
- [ ] **F2. Run the setup.**
  ```
  bass security secureboot-setup
  ```
  Pass: it finishes with no error. It enrolls the Bass keys and the **Microsoft keys** too (this matters: the RTX 4070's boot screen firmware and some option ROMs are signed by Microsoft, and without them the GPU may show nothing at boot).
- [ ] **F3. Turn Secure Boot on in the BIOS** and reboot.
  Pass: the **GPU shows the boot screen** (BIOS logo and Limine menu on the monitor, not black), then Bass boots to the desktop.
  Fail: photo of the screen.
- [ ] **F4. Confirm.**
  ```
  bass security status
  sbctl status
  ```
  Pass: Secure Boot is on and Bass reports it.
- [ ] **F5. Older snapshots still boot** with Secure Boot on (repeat E2).

**How to back out:** if the PC won't boot after you turn Secure Boot on, go into the BIOS (the Del key at startup, or reset the CMOS if you can't see anything), and turn Secure Boot **off**. Bass boots normally again.

---

## Done

- [ ] Everything in A to E passed, or each failure has a fix from Claude and was re-tested.
- [ ] Results of the "record either way" items are sent to Claude: MA3 install (D7f/D7g) and CurseForge AppImage (D1d).
- [ ] Results of D13 (Bass 1.3) and the two owner questions in D13l are sent to Claude.
- [ ] Then tag the release: `git tag v1.3 && git push --tags`.
