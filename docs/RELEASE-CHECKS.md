# Bass 1.6 release checks (on the real PC)

Do these in order, on your own PC. Tick each box as you go.

**If anything fails:** take a photo of the screen, or copy the command output, and send it to Claude. Don't try to fix it first. Write down which item number it was (for example "D4").

**Don't tag v1.6 until everything in A to E passes** (or each failure has been fixed). Section F is optional and goes last.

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
  Pass: `NAME="Bass"`, `ID=bass`, and `PRETTY_NAME="Bass 1.6"`.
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

- [ ] **D10a. Wallpaper Engine.** `bass wallpaper setup`, pick a video and a scene wallpaper on each monitor. Pass: they play; start a fullscreen game: the wallpaper pauses (GPU use drops). Since 1.4 only a fullscreen game (or any fullscreen window) pauses it; Bass Boost on its own no longer does. `bass wallpaper reset` brings back the Bass image.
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
- [ ] **D12b. Adaptive sync works.** Monitor menu: FreeSync on. In a game with MangoHud on and no FPS cap, FPS between 60 and 190 shows no tearing; the monitor's refresh counter (OSD info) follows the FPS.
- [ ] **D12c. FPS cap.** Deadlock (FPS_CAP=auto) with MangoHud on: FPS stays at 197 or below and never tears.

### D13. Bass 1.3

Have ready: a friend in a Discord call (for D13j), the small speaker, CS2 or Deadlock installed, and grandMA3 installed (D7f).

- [ ] **D13a. Upgrade from 1.2** (only if you upgraded from 1.2 instead of installing the ISO; steps in `docs/INSTALL.md`, sections 10 to 12).
  ```
  bass version
  ```
  Pass: it says `Bass 1.6`. After a restart the new boot splash shows (if not: `sudo limine-mkinitcpio`, restart, and record that you needed it). The **Bass Boost** button sits right after the Control Center in the taskbar, and is still there (only once) after you log out and in a second time.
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
    Pass: each game shows its `bass.game.sound` line, and its `Sink:` number is the number of `bass_hear_game_comp` (CS2), `bass_hear_game` (the story game; since 1.5, one that only sends stereo moves to `bass_hear_game_stereo` after a few seconds) and `bass_hear_game_stereo` (the surround=0 game) in the first list. If a native game's stream has **no** `bass.game.sound` line (the game talks to PipeWire directly through SDL), write down which game and tell Claude. The likely fix is to start that game with `SDL_AUDIODRIVER=pulseaudio` (or `SDL_AUDIO_DRIVER=pulseaudio`).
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

### D14. Bass 1.4

This section checks the 1.4 speed pieces. CI has no graphics card, network shaping, fan chip or mouse, so only your PC can.

Have ready: the Ethernet cable, CS2 (app id 730) and Deadlock (1422450) installed and started through Bass (Control Center, **Games**, *Put every game through Bass*), one story game, one DX12 game, a small single-player Proton game, the G703 mouse (receiver and cable), and a friend in a Discord call.

Commands go in a terminal (Konsole). `sudo` asks for your password. "During a game" means: start the game, wait a minute, then Alt+Tab to the terminal. Send Claude everything marked **Record**.

- [ ] **D14a. Upgrade and version.** Get 1.6 (`docs/INSTALL.md`, section 12), restart, then:
  ```
  bass version
  systemctl --user is-enabled bass-net-measure.timer
  ```
  Pass: `Bass 1.6` and `enabled`. The Control Center has a **Mouse** page.
  If not: the upgrade did not finish. Copy the output of the upgrade command.

- [ ] **D14b. Gaming scheduler.** During CS2:
  ```
  cat /sys/kernel/sched_ext/state /sys/kernel/sched_ext/root/ops
  ```
  Pass: `enabled`, then a name starting with `lavd`. After quitting, `cat /sys/kernel/sched_ext/state` says `disabled`.
  Then `bass game set 730 sched=off`, start CS2 again: it stays `disabled`. Put it back with `bass game reset 730`. (Using `game set` leaves a saved profile behind, and the game-start window then stops appearing for that game. `reset` removes it, along with any other Bass settings you saved for CS2.)
  If not: the scheduler is not switching on (or off) with the game. **Record** both lines.

- [ ] **D14c. Steady GPU clocks.** During CS2, in the main menu:
  ```
  nvidia-smi -q -d CLOCK
  ```
  Pass: the "Graphics" clock under "Clocks" stays near the one under "Max Clocks". During a story game it goes up and down freely, and after quitting CS2 it drops again when the PC is idle.
  Also run `bass boost on`, read what it prints, then `bass boost off`. If it prints "could not lock NVIDIA clocks", this driver refuses `nvidia-smi -lgc`: the switch then does nothing, and games are otherwise fine. **Record** which it was.

- [ ] **D14d. Tearing.** Open Control Center, **Speed & screens**. **Record** whether it says "Tearing allowed: competitive games" or "Tearing isn't supported by the graphics driver yet".
  Bass reads this with `drm_info`, which does not come with Bass. Without it Bass assumes it is supported. To check for real:
  ```
  paru -S drm_info
  drm_info -j | jq '.[].driver.caps.ATOMIC_ASYNC_PAGE_FLIP'
  rm -f "$XDG_RUNTIME_DIR/bass/tearing-supported"
  ```
  Pass: the second command prints a number for each graphics card (1 = supported, 0 = not). If it prints `null`, Bass is looking in the wrong place: **Record** the output of `drm_info -j`.
  Then play CS2 (no FPS cap, MangoHud on) for two minutes, quit, and start it again. CS2's window name is learned on the first start and used from the second.
  ```
  bass game show 730
  grep -A6 bass-tearing ~/.config/kwinrulesrc
  ```
  Pass during the second start: `bass game show` lists a `winclass`, the rule is there, FPS goes above 200 and you can see a thin tear line in fast turns. After quitting, the `grep` prints nothing.
  Also during Deadlock the rule says `steam_app_1422450`.
  If `winclass` stays empty: Bass could not ask KWin for the name, so CS2 simply gets no tearing. **Record** `journalctl --user -b -u plasma-kwin_wayland.service | tail -n 50`.

- [ ] **D14e. Background tasks pause.** Before a game, and again during one:
  ```
  systemctl --user is-active bass-backup.timer bass-update-reminder.timer bass-clean-reminder.timer kde-baloo.service
  systemctl is-active snapper-cleanup.timer fstrim.timer man-db.timer paccache.timer plocate-updatedb.timer
  systemctl --user list-unit-files 'kde-baloo*'
  ```
  Pass: whatever said `active` before says `inactive` during the game, and `active` again after quitting. The last command lists `kde-baloo.service` (the file search service on Plasma 6).
  If `kde-baloo.service` is not listed, the name is different and file search is not paused: **Record** `systemctl --user list-units '*baloo*'`.

- [ ] **D14f. Ping stabiliser.** With no game running:
  ```
  bass net measure --force
  bass net shape status
  ```
  Pass: after about half a minute it shows your download and upload speed and three ping numbers that look sensible for your line. (This also shows that Cloudflare takes the upload test, `__up`.) If it stores nothing, **Record** what it printed.
  Force it on for this test, then start a game:
  ```
  mkdir -p ~/.config/bass && echo NET_SHAPE=on >> ~/.config/bass/bass.conf
  ```
  Steam pauses downloads while a game runs, so first turn on Steam, **Settings**, **Downloads**, **Allow downloads during gameplay**. Turn it off again after this check.
  During the game:
  ```
  nic=$(ip route get 1.1.1.1 | awk '{print $5; exit}')
  tc qdisc show dev "$nic"
  tc qdisc show dev ifb-bass
  ```
  Pass: both show `cake`. Start a big Steam download and run `ping -c 30 1.1.1.1` with the game running, then quit the game and ping again while it still downloads. Pass: the times are steadier with the game running. While it downloads at full speed, open `top`, press `1`: **Record** the highest `si` number (the CPU cost).
  After quitting: the first `tc` command shows `fq` again and the second says the device does not exist. Then undo the forcing:
  ```
  sed -i '/^NET_SHAPE=/d' ~/.config/bass/bass.conf
  ```
  If `cake` never appears, the kernel is missing a network piece (CAKE, IFB or mirred): **Record** `journalctl -b | grep -iE 'cake|ifb|mirred' | tail`.

- [ ] **D14g. Shader caches.** During Deadlock:
  ```
  p=$(pgrep -f -n -i 'deadlock.exe|project8.exe'); tr '\0' '\n' </proc/$p/environ | grep -E '__GL_SHADER|VKD3D_SHADER'
  ```
  Pass: two `__GL_SHADER...` lines and a `VKD3D_SHADER_CACHE_PATH` line. After playing a DX12 game for a few minutes, `ls -R ~/.cache/bass/vkd3d` shows a file in the folder with that game's app id. **Speed & screens** shows a "Shader cache" line with a size.
  If not: shaders still go to the old places, so stutter after reinstalls stays as before.

- [ ] **D14h. Measure (bench).** Control Center, **Games**, Deadlock, *Measure*. Play Deadlock three times, the same map or route, each at least 90 seconds. Then change one thing (for example Gaming scheduler: Off), Save, *Measure*, and play three more.
  Pass: after each game a "Measured Deadlock" popup says how many are left. No FPS overlay appears (unless you had it on). The page shows a Before/After table with a verdict, and:
  ```
  bass bench show 1422450 --json
  ls ~/.local/share/bass/bench/1422450
  ```
  shows two groups of 3 runs. **Record** the output. The spread of each group of runs is the number after `spread_pct`.
  Each `spread_pct` should be under 5. If one is over 5, three runs are too few on this game: tell Claude, and use `BENCH_RUNS=5` in `~/.config/bass/bass.conf` (or `bass bench 1422450 --runs 5`). That only applies to the `bass bench` command in a terminal; the *Measure* button on the Games page always asks for 3.
  Also start a game and quit within 30 seconds of a Measure: the count left does not change.
  If no popup ever appears, MangoHud did not log: **Record** `ls -R ~/.local/share/bass/bench`. (`bass game report` may say "too few frames" right after a measurement; that is a known rough edge.)

- [ ] **D14i. Fast Windows sync (NTSync).**
  ```
  ls -l /dev/ntsync
  ```
  Play a Proton game for a minute, quit, then `bass game show <app id>`. Pass: `/dev/ntsync` exists and `ntsync_last` says `in use`. Then `bass game set <app id> ntsync=0`, play a minute again: it says `not in use`. Put it back with `bass game reset <app id>`. (`game set` leaves a saved profile behind, which stops the game-start window for that game. `reset` removes it, along with any other Bass settings you saved for the game.)
  If it says `not in use` both times, the game is not using NTSync: **Record** which Proton it uses. Nothing breaks.

- [ ] **D14j. Game first (priority).** During a game:
  ```
  systemctl --user status bass-game.slice
  systemctl --user show -p CPUWeight bass.slice bass-game.slice
  cat /sys/fs/cgroup/user.slice/user-$(id -u).slice/user@$(id -u).service/cgroup.controllers
  ```
  Pass: the first lists a `bass-game-...scope` with the game inside, the second shows `CPUWeight=1000` for `bass.slice`, and the third includes `cpu`. Steam still says "Running", Shift+Tab opens the Steam overlay, Steam's **Stop** button stops the game, and Bass Boost turns off afterwards (`bass boost status`).
  If not: games start as they did in 1.3. **Record** the output.

- [ ] **D14k. Discord screen share (watch item).** Stream your screen to your friend while playing. In Vesktop's share window pick **1080p, 30 fps** once; next time it should still be picked (Vesktop remembers it). Then press Ctrl+Shift+I in Vesktop, click **Console**, type `navigator.userAgent`, press Enter.
  **Record** the number after `Chrome/`, and whether `nvidia-smi -q -d UTILIZATION` shows the **Encoder** above 0% while streaming.
  Expected today: the encoder stays at 0% (the card is not used), and the game stays smooth even if the stream drops frames. An encoder above 0% would be good news: tell Claude.
  If the game stutters while you stream, Discord is taking time from the game: **Record** the game and what you saw. If the quality is not remembered, pick it each time you share and tell Claude.

- [ ] **D14l. Game fans (hardware check).** During a game:
  ```
  sensors
  bass fan status
  systemctl is-active bass-fan-game
  ```
  Pass: `sensors` has an `it8688` section, status says "case fans ramp earlier while you play", and the loop is `active`. The case fans speed up as the PC warms.
  - **Which fan is the CPU fan:** Bass leaves `fan1` alone because it expects that to be the CPU_FAN header (`BASS_FAN_CPU_HEADER=1`). In the BIOS (Smart Fan 5) note the CPU fan's speed and compare it with `fan1` in `sensors`. **Record** all the fan speeds and which is which.
  - After quitting, the fans settle back to the BIOS curve and `bass fan status` does **not** say "the fan loop stopped". This shows that a normal stop counts as clean (`SERVICE_RESULT=success`). If it does say that after every game, **Record** `journalctl -b -u bass-fan-game | tail`.
  - During a game run `sudo systemctl kill -s KILL bass-fan-game`. Pass: within 2 seconds the fans are on the BIOS curve again (speed follows temperature), and `bass fan status` says the loop stopped.
  - During a game, hold the power button until the PC is off (save your work first). Pass: after the next start the fans behave as the BIOS set them.

  **If any part of this check fails**, the game fan profile must be off. Switch it off on your PC now:
  ```
  mkdir -p ~/.config/bass && echo FAN_GAME=off >> ~/.config/bass/bass.conf
  ```
  and tell Claude, who then changes the default for good: the one line `BASS_FAN_GAME_DEFAULT=auto` in `packages/bass-cli/lib/fan.sh` becomes `BASS_FAN_GAME_DEFAULT=off`.

- [ ] **D14m. Proton fallback.** Make a broken test Proton (copy the whole block):
  ```
  d=~/.steam/steam/compatibilitytools.d/bass-test-broken
  mkdir -p "$d"
  printf '#!/bin/sh\nexit 1\n' > "$d/proton"; chmod +x "$d/proton"
  cp /usr/share/steam/compatibilitytools.d/proton-ge-custom/toolmanifest.vdf "$d/"
  echo '1 bass-test-broken' > "$d/version"
  printf '"compatibilitytools"\n{\n "compat_tools"\n {\n  "bass-test-broken"\n  {\n   "install_path" "."\n   "display_name" "Bass test: broken"\n   "from_oslist" "windows"\n   "to_oslist" "linux"\n  }\n }\n}\n' > "$d/compatibilitytool.vdf"
  ```
  Restart Steam. For the small Proton game: Properties, Compatibility, force **Bass test: broken**. Start it.
  Pass: it starts anyway. Leave it running: after it has run for 30 seconds a popup says it crashed with `bass-test-broken` and Bass started it again with Proton-GE. **Games** shows "Proton version: Proton-GE (chosen by Bass after a crash)", and `bass game show <app id>` lists `proton_run`. Start it again and press Steam's **Stop**: it stops.
  Then clean up: in Steam set Compatibility back, and
  ```
  bass game reset <app id>
  rm -rf ~/.steam/steam/compatibilitytools.d/bass-test-broken
  ```
  `reset` forgets the Proton choice and also resets that game's saved Bass profile.
  Last: start a game normally and quit it within 30 seconds. Pass: it does **not** start a second time.
  If the retry does not happen, **Record** the popups and `journalctl --user -b | grep bass-game | tail`.

- [ ] **D14n. Crash safety.** During CS2 (with `NET_SHAPE=on` added as in D14f, so there is shaping to undo):
  ```
  pkill -9 -f '^[^ ]*bash [^ ]*bass-game /'; pkill -9 -f 'linuxsteamrt64/cs2'
  sleep 8
  cat /sys/kernel/sched_ext/state
  systemctl is-active bass-fan-game
  tc qdisc show dev "$(ip route get 1.1.1.1 | awk '{print $5; exit}')"
  grep bass-tearing ~/.config/kwinrulesrc
  systemctl --user is-active bass-backup.timer kde-baloo.service
  nvidia-smi -q -d CLOCK
  ```
  Pass: `disabled`, `inactive`, `fq` (no `cake`), no tearing rule, the timer and file search back as before the game, and clocks free. Remove the `NET_SHAPE` line afterwards.
  If something stays on: **Record** which, then restart the PC (that clears all of it). If `bass boost off` seems to hang, look for a password window behind other windows.

- [ ] **D14o. Nothing runs when you are not playing.** With no game running and Piper closed:
  ```
  systemctl list-units --type=service --state=running | grep -iE 'bass|scx|ratbag'
  systemctl --user list-units --type=service --state=running | grep -iE 'bass|scx|ratbag'
  ```
  Pass: both print nothing. (In the first 15 minutes after a start, `bass-net-measure` may show once while it tests the line.)
  If something is listed, part of Bass is still running when it should not be, using memory or changing how the PC behaves: **Record** it. Restarting the PC clears it for now.

- [ ] **D14p. Mouse.** First save how the system sees the mouse (install `libinput-tools` with `sudo pacman -S libinput-tools` if the command is missing):
  ```
  sudo libinput list-devices > ~/mouse-before.txt
  bass mouse status
  ```
  Then Control Center, **Mouse**, *Set up straightening*, **log out and back in**, and:
  ```
  sudo libinput list-devices > ~/mouse-after.txt
  diff ~/mouse-before.txt ~/mouse-after.txt
  cat /etc/libinput/local-overrides.quirks
  ```
  Pass: the only difference is that `Rotation:` for the G703 is no longer `n/a` (event numbers may also change). The mouse appears once, as `046d:4086` over the receiver. KWin reports rotation as supported (`supportsRotation`): the page shows the swipe box.
  - **Swipe test:** swipe 10 times, *Apply*. Pass: it suggests a believable angle and side swipes now run straight on the desktop. *Undo* puts it back.
  - **In games:** set 10 degrees with the slider and check a straight swipe in CS2 (raw input on) and Deadlock. **Record** whether the aim tilts with it. If only the desktop tilts, straightening does not help in games.
  - **Speed curve:** choose *Gentle*, then `grep -A6 'Libinput' ~/.config/kcminputrc`. Pass: under your mouse's name, `PointerAcceleration` is `-0.5` (or `-0.500`) and `Rotation` is your angle. Put it back on *Flat*.
  - **Cable:** plug the cable in and open the page: set the angle and curve once for this connection too.
  - **Unplug during the test:** choose *Gentle*. Click the swipe box, pull the receiver out (cable unplugged too), and close the Control Center with Alt+F4 (the mouse is gone, so use the keyboard). Plug the receiver back in, then:
    ```
    bass mouse status --json
    busctl --user -- get-property org.kde.KWin /org/kde/KWin/InputDevice/<device> org.kde.KWin.InputDevice pointerAccelerationProfileFlat
    ```
    Put the `"device"` name from the first command in place of `<device>`. Pass: it says `b false`, and the pointer feels like *Gentle* (slow movements and quick flicks travel differently). Log out and back in, run both commands again: still `b false`.
    `b true` means the flat curve from the swipe test stuck. If it is `true` only before the log-out, KWin was still holding the old setting; if it is `true` after it too, your curve was not saved back. Either way **Record** which, and choose *Gentle* again to fix it. Put it back on *Flat* when done.
  - **Piper:** *Open Piper*, check it shows the G703, change the DPI, close it. `systemctl is-active ratbagd` says `inactive`. Try once more, closing the Control Center first and Piper second: still `inactive`. Switch the mouse off and on: the DPI stays.

  If the page says "Rotation stopped working after an update" or "Your system ignored the straightening", or names look wrong, **Record** `bass mouse status --json` and:
  ```
  busctl --user call org.kde.KWin /org/kde/KWin/InputDevice org.freedesktop.DBus.Properties Get ss org.kde.KWin.InputDeviceManager devicesSysNames
  busctl --user introspect org.kde.KWin /org/kde/KWin/InputDevice/<the device name from bass mouse status --json>
  ```

- [ ] **D14q. Boot login screen looks like the lock screen.** Restart the PC and take a photo of the login screen with your phone. Move the mouse so the password box shows. Log in, press **Meta+L**, move the mouse, and compare.
  Pass: same picture (blurred the same way behind the password box), same font in the clock and names, same mouse pointer.
  If it differs, **Record** which of picture, font, pointer or brightness, send both photos, and add the output of:
  ```
  grep -rE '^(Current|Font|CursorTheme)=' /usr/lib/sddm/sddm.conf.d /etc/sddm.conf.d /etc/sddm.conf
  ```
- [ ] **D14r. Cleaner 7.1.** 7.1 must be set up (Control Center, **Sound**). Log out and in once after the upgrade, then:
  ```
  grep -c 'channelmix.upmix = false' ~/.config/pipewire/pipewire.conf.d/60-bass-hear.conf
  pactl list short sinks | grep -wE 'bass_hear_game(_comp|_stereo)?'
  ```
  Pass: a number of 3 or more, and exactly three lines. If the second command shows fewer, the 7.1 sink did not load: **Record** the output of `journalctl --user -u pipewire -b | grep -i filter-chain | tail -n 20`.
  Then play two games for a few minutes each, using headphones in the game's own audio settings and 7.1/surround where the game offers it: the story game (it should output 7.1) and the small single-player Proton game (it may only output stereo). For each, run `bass game reset <app id>` first so the game-start window shows, untick *Remember for this game*, and leave *7.1 surround* on (the window says "Full sound"). During the game run `pw-top`, find the game's line under `bass_hear_game` (since 1.5 a stereo game moves to `bass_hear_game_stereo` after a few seconds) and read the FORMAT column (press `q` to quit). It shows something like `F32LE 8 48000`: the middle number is the number of channels. **8** means the game sends 7.1, **2** means stereo. For a stereo game the two settings below now sound the same.
  Then start the same game again, untick *Remember for this game* and switch *7.1 surround* off (the window says "Stereo"), and play the same scene.
  **Record**, for each game: the FORMAT number (8 or 2); in Full sound, whether sounds on your left and right come from the sides; which sounds clearer and more detailed, Full sound or Stereo; whether loud scenes (explosions, gunfire) sound squashed or pumping in Full sound; and whether the deep bass is too much, too little or right.
- [ ] **D14s. Wallpaper Engine scene wallpapers.** Before upgrading, note which Wallpaper Engine wallpaper each monitor shows (a phone photo is enough), including the scene with the butterflies and the character that looked wrong. After the upgrade and restart, log in, then:
  ```
  grep -c 'wallpaperplugin=com.github.captsilver.wallpaperEngineKde' ~/.config/plasma-org.kde.plasma.desktop-appletsrc
  grep -c 'wallpaperplugin=com.github.catsout.wallpaperEngineKde' ~/.config/plasma-org.kde.plasma.desktop-appletsrc
  journalctl --user -b -u plasma-plasmashell | grep -i 'wallpaper engine' | head -n 5
  ```
  Pass: each monitor still shows the same wallpaper without picking it again; the first number is the number of monitors that use Wallpaper Engine and the second is 0. If a monitor lost its wallpaper, **Record** the output of the three commands, then pick it again (right-click the desktop, *Configure Desktop and Wallpaper*).
  Then open the scene with the butterflies and the character and compare with your photo. **Record**: whether the character is whole and sharp (not cut off or blocky), whether the butterflies look 3D and move, whether the colours look normal (not blown out), and which effects (if any) are still missing.
  Leave it on the desktop for 10 minutes, play a game for a few minutes, then:
  ```
  coredumpctl list --since today
  ```
  Pass: no `plasmashell` line. If there is one, **Record** it and run `bass wallpaper reset`.

- [ ] **D14t. Log out during a game.** Add `NET_SHAPE=on` as in D14f, so there is shaping to undo. Before the game, run `bass speed status` and keep what it prints. Start CS2 and wait for the main menu. Without closing the game, open the start menu and choose **Log Out** (if a window asks, confirm). Log back in, wait 30 seconds, then:
  ```
  systemctl status bass-scx bass-fan-game
  tc qdisc show dev "$(ip route get 1.1.1.1 | awk '{print $5; exit}')"
  bass speed status
  bass boost status
  ```
  Pass: both units are "could not be found" or `inactive (dead)`, the network line shows `fq` (no `cake`), `bass speed status` prints the same as before the game, and `Bass Boost: off`. Remove the `NET_SHAPE` line afterwards.
  If something stays on: **Record** which, and the output of `journalctl --user -b -u bass-boost-restore`, then restart the PC (that clears all of it).

### D15. Bass 1.5

This section checks what 1.5 adds. CI has no graphics card, real sound server or head model listening test, so only your PC can.

Have ready: one Proton story game started through Bass with 7.1 on (not a competitive one), a second game that only makes stereo, and your headphones in the GoXLR. Get the app ids with `bass game list`. Replace `<id>` below with the number. Send Claude everything marked **Record**.

- [ ] **D15a. Find best settings finishes.** First run `bass game show <id>` and keep what it prints. Then Control Center, **Games**, pick the game, **Save**, *Find best settings*, and play it (at least 90 seconds each time) until the finished popup comes, about 18 plays. Now and then:
  ```
  bass tune status
  ```
  Pass: the plays-left number goes down by one after each play, and at the end:
  ```
  bass game show <id>
  cat ~/.config/bass/games/<id>.conf
  ```
  The only speed settings that differ from before are the ones the popup lists as **Kept**, and the file has a `TUNED=` line with today's date. Frame generation, DLSS and tearing are as before. **Record** the popup text.
- [ ] **D15b. Stop in the middle.** On another game (or the same one again), *Find best settings*, play a few times, then *Stop finding best settings* while a setting is being tested. Pass: `bass game show <id>` shows what it showed before you started, except settings that were already kept, and `bass tune status` no longer shows the game as being tested.
- [ ] **D15c. A crash at the start counts for nothing.** While Find best settings runs, note the plays left, start the game and close it within 30 seconds. Pass: the number has not changed, and the next full play tests the same setting.
- [ ] **D15d. Stutter report.** Tick *Find stutter causes*, **Save**, play for 10 minutes while something else is busy (a Steam download is good), quit, then:
  ```
  bass game report <id>
  ```
  Pass: the Games page and the command show `Stutter causes` lines with times that match the play, or say there were no stutters. **Record** the lines.
- [ ] **D15e. The watcher is light.** With *Find stutter causes* on, Steam open and the game running, wait 10 minutes, then Alt+Tab to a terminal:
  ```
  systemctl --user list-units 'bass-game-helper-*-detective.service'
  systemctl --user show <the name it lists> -p CPUUsageNSec
  ```
  Pass: the number is under `3000000000` (3 seconds, which is 0.5% of one processor core). The default is `DETECTIVE_PROC_EVERY=2`. If the number is higher, slow the watcher down with one line, then repeat (try 4 if 3 is still too high):
  ```
  mkdir -p ~/.config/bass && echo DETECTIVE_PROC_EVERY=3 >> ~/.config/bass/bass.conf
  ```
  **Record** the number.
- [ ] **D15f. The new head model, once.** After the upgrade, restart and log in (7.1 must have been set up before). Then:
  ```
  pacman -Ql bass-hrtf
  bass audio hear status
  grep -c 'bq_lowpass name = lfe' ~/.config/pipewire/pipewire.conf.d/60-bass-hear.conf
  journalctl --user -b -u bass-boost-restore -u pipewire
  ```
  Pass: the package lists `/usr/share/bass/hrtf/sadie-ii-ku100-48k.sofa`; status says `Head model: Neumann KU100 (SADIE II)` with no "next time you log in"; the grep prints at least 1. You hear sound and Discord finds your mic. Then repeat D13g's "Same loudness" pink noise test: 7.1 and stereo are within about 1 dB. **Record** the status lines, and whether voices and footsteps sound better or worse than before.
  **Only at the very first login after upgrading from 1.4** (skip this on a fresh install, or if you check later): the log shows PipeWire stopped and started **once** right after that login. Restart the PC once more and run the last command again: this time PipeWire is started and not restarted.
  If `pacman -Ql` fails or there is no `.sofa`, **Record** it: 7.1 then uses the old head model.
- [ ] **D15g. Deep rumble only.** This plays a rising tone on the deep rumble channel only:
  ```
  ffmpeg -y -f lavfi -i "aevalsrc=0.3*sin(2*PI*(30*t+24.25*t*t)):d=20" -af "pan=7.1|LFE=c0" /tmp/bass-lfe.wav
  pw-play --target bass_hear_game /tmp/bass-lfe.wav
  ```
  Pass: it starts as a deep hum, gets quieter quickly as the pitch rises, and is almost gone well before the end. No clear mid-pitched tone comes through.
- [ ] **D15h. A stereo-only game moves to stereo.** Start the stereo-only game with *7.1 surround* on, wait 5 seconds, then:
  ```
  pactl list short sinks
  pactl list sink-inputs | grep -E "Sink:|application.name|Sample Specification|bass.game.sound"
  pw-top
  ```
  Pass: the game's `Sink:` number is the number of `bass_hear_game_stereo`, and in `pw-top` (press `q` to quit) the middle number of the game's FORMAT column is **2**. Then move the game back to *Bass Game (surround)* in the volume applet. Pass: it stays there. If the game never moves, **Record** the `pactl` output.
- [ ] **D15i. A 7.1 game stays on 7.1.** Start the story game, set its audio to 7.1 or surround, and run the same commands. Pass: it stays on `bass_hear_game` and the middle number in FORMAT is **8**.
- [ ] **D15j. Nothing is left behind.** Quit all games, wait 10 seconds, then:
  ```
  systemctl --user list-units 'bass-game-helper-*'
  ```
  Pass: it lists 0 units. Bass ships no built-in benchmark yet. If one is added later: a game with one runs its benchmark by itself in every measured play.

### D16. Bass 1.6 (voice)

- [ ] **D16a. Deadlock, everything closed.** Quit Steam and Grimoire. Tap Meta+Z, say "Bass, open Deadlock". Pass: Grimoire opens, the game starts with mods, and no "Processing Vulkan shaders" window stays up. **Record** what `bass voice open deadlock` prints if it does stay up.
- [ ] **D16b. Grimoire already open.** Open Grimoire by hand, then say it again. Pass: the game starts with mods.
- [ ] **D16c. Which one.** Say "Bass, open Minecraft". Pass: the list shows your packs above everything, and saying a name or number picks it.
- [ ] **D16d. CurseForge.** Pick a pack you have played. Pass: the Minecraft launcher opens with that pack selected. **Record** `ls ~/Documents/curseforge/minecraft/Install` if CurseForge opens instead.
- [ ] **D16e. Vacuum** (after `bass voice vacuum setup`). Start it cleaning, tap Meta+Z. Pass: it stops within about 2 seconds and goes on when Bass is done. **Record** how long it takes.

- [ ] **D16f. Teach Bass your voice.** Control Center, Extras, *Teach Bass your voice*, at your normal mic and distance. Pass: it ends with a score. **Record** the score.
- [ ] **D16g. It offers itself once.** At the first login after the upgrade the window opens by itself. Press *Not now*, log out and in. Pass: it does not come back, and Discord was never muted by it.

### D17. Automatic overclocking (bass oc)

None of this has run on the real PC before you do it: the search was tested on a pretend PC, the loads on a software GPU and another processor.

- [ ] **D17a. The CPU answers.** `sudo modprobe ryzen_smu && cat /sys/kernel/ryzen_smu_drv/codename`. Pass: `12`. Then `sudo modprobe -r ryzen_smu`.
- [ ] **D17b. The graphics load runs.** `sudo /usr/lib/bass/bass-oc-gpuload --seconds 20`. Pass: `"errors": 0` and a renderer that says RTX 4070. While it runs, `nvidia-smi` in another window shows close to 200 W. **Record** the line and the watts.
- [ ] **D17c. The processor load runs.** `sudo sh -c '/usr/lib/bass/bass-oc-cpuload --make-ref /tmp/r && /usr/lib/bass/bass-oc-cpuload --ref /tmp/r --cpu 0 --seconds 20'`. Pass: `"errors": 0`.
- [ ] **D17d. Start and stop.** Speed & screens, *Find the best speed*, wait for a line that says *trying*, then *Stop*. Pass: `bass oc status` says it stopped, and `nvidia-smi -q -d POWER` shows the default limit again.
- [ ] **D17e. A night.** Start it and leave it. Pass: it says *on* in the morning. **Record** everything `bass oc status` prints.
- [ ] **D17f. Restart and sleep.** Restart, then sleep and wake. Pass: `systemctl status bass-oc bass-oc-resume` shows no error after either.
- [ ] **D17g. A game.** *Measure* a game with a built-in benchmark, once with it on and once with *Turn off*. **Record** both averages and 1% lows.

### D18. HUD, sound delay, Prepare game, wireless VR

- [ ] **D18a. HUD.** Discord open on the Philips, start a game. Pass: the strip is at the top with moving FPS, both temperatures and a ping; Discord is right below it; the keyboard stays in the game. Quit: the strip goes, Discord is back where it was.
- [ ] **D18b. HUD and anti-cheat.** Start each online game you play once. Pass: it starts and lets you join a match. **Record** any that does not.
- [ ] **D18c. Sound delay.** In a game, `pw-top`. Pass: QUANT of the GoXLR line is 256 (128 in a competitive game), and no crackling for 10 minutes. After quitting `pw-metadata -n settings | grep force` shows 0. **Record** `cat ~/.local/state/bass/games/*.audio` if there is one.
- [ ] **D18d. Prepare game.** *Prepare game* on a DX11 or DX12 game. Pass: it ends with *Ready*. Then `ls ~/.local/share/Steam/steamapps/shadercache/<app id>/nvidiav1/GLCache/*/*/` shows `bass_prepared.bin`. **Record** its size (`ls -lh`) and how long it took.
- [ ] **D18e. Does it help?** *Measure* the game before and after preparing, both times after *Clean up* of the shader caches. **Record** the spikes.
- [ ] **D18f. VR with the cable.** Set up, *Turn on with the USB cable*, connect, start one VR game. Pass: picture, sound and both controllers work. **Record** how it feels.
- [ ] **D18g. VR over Wi-Fi.** *Turn on (Wi-Fi)*, connect, *Check the connection*. **Record** the sentence. In the game, `sudo nft list table inet bass_vr` shows the table and `bass net shape status` does not say *on now*. Close WiVRn on the PC. Pass: the table is gone and `firewall-cmd --get-zone-of-interface=tailscale0` says *no zone*.
- [ ] **D18h. Lighter helpers.** In a game with the HUD on: `systemctl --user list-units 'bass-game-helper*'`, then `systemd-cgtop --user -n 3 -d 5 | grep -i bass`. **Record** the %CPU of each.
- [ ] **D18i. Disk check.** `sudo systemctl start bass-disk-check`, then `sudo btrfs scrub status /`. Start a game. Pass: within 10 s the status says *aborted* (paused); after quitting it goes on within about a minute. At the end `cat /var/lib/bass/disk-check` starts with *ok*. **Record** how long it took.
- [ ] **D18j. Start-up time.** **Record** `systemd-analyze; systemd-analyze blame | head -15; systemd-analyze critical-chain`.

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
- [ ] Results of D14 (Bass 1.4), with everything marked **Record**, are sent to Claude.
- [ ] Results of D15 (Bass 1.5) and D16 (Bass 1.6), with everything marked **Record**, are sent to Claude.
- [ ] Results of D17 (automatic overclocking), with everything marked **Record**, are sent to Claude.
- [ ] Results of D18, with everything marked **Record**, are sent to Claude.
- [ ] Then tag the release: `git tag v1.6 && git push --tags`.
