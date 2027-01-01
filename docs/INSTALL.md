# Installing Bass

## 1. Download the ISO

1. Open **https://github.com/WalmartCorpse/bass/actions** (signed in to GitHub).
2. Click the newest run with a **green check** on branch `bass-1.0` that has **bass-iso** under Artifacts. Normal updates are built without one; ask Claude for an ISO build (a commit with `[iso]` in its message).
3. Scroll to **Artifacts** and download **bass-iso**. You get a .zip, about 4–6 GB.
4. Unzip it. Inside are `bass-1.6-x86_64.iso` and a `.sha256` file.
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
  sudo dd if=bass-1.6-x86_64.iso of=/dev/sdX bs=4M status=progress oflag=sync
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

- **Wallpaper Engine:** keep Wallpaper Engine installed in Steam (it only downloads your Workshop wallpapers). Run `bass wallpaper setup` once, then right-click the desktop, *Configure Desktop and Wallpaper*, Wallpaper type **Wallpaper Engine**, and pick one per monitor. It pauses while a game or any other window is fullscreen. If a wallpaper crashes the desktop, run `bass wallpaper reset` (from Yakuake/F12, or a TTY with Ctrl+Alt+F3).
  - **Which wallpapers look right:** in the Steam Workshop, filter by **Type: Video**. Video wallpapers play through mpv and always look right. **Scene** wallpapers are drawn by the plugin's own re-implementation of Wallpaper Engine (it runs on Vulkan). Since Bass 1.4 most of them look right, including 3D objects, glow and moving characters; a few effects are still missing (fluid, shadows, some character animation), so a few can still look odd. That is the plugin, not your PC or Steam. If a Scene wallpaper looks off, pick a Video one.
- **OBS:** open OBS: the **Bass** profile is ready (NVENC, 2560×1080, 60 fps). Recordings get six audio tracks: 1 stream mix, 2 game, 3 chat, 4 music, 5 system, 6 mic. If OBS was already set up, run `bass obs setup`.
- **Fan control:** by default your BIOS fan curves run the fans. `bass fan on` turns on CoolerControl (and the driver for your board's fan chip). Then:
  1. Open CoolerControl and make your fan curves.
  2. On its **Modes** page, save three Modes named **Quiet**, **Balanced** and **Performance** (each with its own curves).
  3. Run `bass fan link` (or the Control Center button). From then on **Bass Boost switches the fans to Performance** and back to Balanced when it's off (after 10 s, so the PC can cool down). Show Mode uses Performance too.
  `bass fan off` hands the fans back to the BIOS.
- **Boot sound and sound theme:** a short bass hit plays once after each boot. `bass sound boot off` silences it. To use your own sound: `bass sound set dialog-error ~/my-sound.ogg` (any event `bass sound check` lists); `bass sound reset` undoes it.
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
  - *Bass Boost while this game runs*: on when the game starts, off when it closes (on for every game since 1.3, see below).
  - *FPS overlay*: MangoHud. In game, **Shift+F2** starts and stops a recording, and `bass game report` then shows average FPS, 1 % lows and stutters.
  - *Frame generation* (needs Lossless Scaling from Steam) and *Newest DLSS*: they hook into the game, so they are off everywhere until you turn them on for one game. Only use them in single-player games.
  - *Proton version*: then `bass game proton <id>` (Steam closed).
- **Hear better:** Control Center, **Sound**, *Set up 7.1* (or `bass audio hear on`). Games get virtual 7.1 surround for your headphones (clearer footsteps), everything gets the HD 280 PRO correction, and Discord gets a voice-clarity lift. `bass audio hear off` puts sound back exactly as before. For a game "focus" sound, load the EasyEffects preset **Bass-Game-Focus**.
- **Instant replay:** in OBS, Start Replay Buffer (or `bass obs replay start`). `bass obs replay save` keeps the last 60 seconds. Tip: System Settings, Keyboard, Shortcuts, Add New, Command, `bass obs replay save`, and give it a key.
- **Quieter Show Mode:** `bass show power balanced` keeps Balanced fans while you program shows.
- **grandMA3** now runs in a sandbox: it only sees its own folder and `~/Shows`.
- **Sleep:** the NVIDIA settings for waking up without a black screen are on.
- **Ultrawide window tiles:** KDE already gives the 21:9 screen a 25/50/25 layout. Hold Shift while dragging a window to drop it into a tile; Meta+T changes the layout.
- **Updates for Bass itself:** see `docs/SIGNING.md` (a one-time key, about 5 minutes). After that, Control Center, Updates updates Bass too, no reinstall.

## 10. New in Bass 1.3

### Getting 1.3

1.3 is part of Bass 1.6 now: get 1.6 (section 12). If your PC ran 1.2, also do this once after the upgrade.

- **After upgrading:**
  1. Restart the PC. The boot image is rebuilt by itself during the upgrade, so the new boot splash shows. If you still see the old one, run this once and restart again:
     ```
     sudo limine-mkinitcpio
     ```
  2. If 7.1 was on in 1.2, it updates itself for 1.3 (the first time a game starts, or when you open Control Center, **Sound**) and switches over the next time you log in. Until then games sound like in 1.2. To switch over right away: Control Center, **Sound**, *Update now (restarts sound)* (or `bass audio hear migrate now`).
  3. Games you set up in 1.2 get Bass Boost switched on once, by themselves. Turn it off for one game with `bass game set <id> boost=0`.

### Sound per game

- **Set up 7.1 once:** Control Center, **Sound**, *Set up 7.1*. From then on every game plays in the Bass 7.1 on your headphones.
- **Competitive tuning is automatic:** competitive games (CS2, Deadlock, Apex, Overwatch, Marvel Rivals, THE FINALS, Rainbow Six Siege, ...) also get clearer footsteps and callouts. Every other game gets the full sound.
- **Competitive games** (CS2, Deadlock and the rest of Bass's competitive list) make their own 3D headphone sound, so since 1.3.6 Bass gives them clean stereo with the competitive tuning, never its 7.1 on top. In the game, set the audio to **Headphones**.
- **Change it for one game:** Control Center, **Games**, pick the game: *7.1 surround* (off = stereo) and *Sound* (Automatic, Competitive or Full). Or: `bass game set <id> surround=0`, `bass game set <id> sound=full`. `bass game sound <id>` shows where a game's sound goes.

### Games

- **Every game through Bass at once:** quit Steam (Steam, Exit), then Control Center, **Games**, *Put every game through Bass* (or `bass game add --all`). Steam tools (Proton, Steam Linux Runtime) are skipped. Do it again after installing new games.
- **Game-start window:** the first time a game starts through Bass, a small window shows its sound (7.1 surround, competitive tuning as Bass picked it) and a few play options (FPS overlay, FPS cap, ultrawide; frame generation only for games without online anti-cheat). Press Enter or Play, or leave it: after 10 seconds (30 seconds after you last touched something) the game starts with what it shows. Closing the window starts the game too. Only Play or Enter with *Remember for this game* ticked (the default) saves your choice, and then the window does not come back for that game; frame generation only ever comes from a saved choice. You can change it later with `bass game set`, or `bass game reset <id>` to see the window again. To turn it off for every game: Control Center, **Games**, untick *Game-start window* (or `bass game prompt off`).
- **Bass Boost is automatic:** it turns on when a game that starts through Bass starts, and off when it closes. By hand: **Meta+Shift+B** or the **Bass Boost** button next to the Control Center in the taskbar. A popup says on or off.

### Talk to Bass

1. Tap **Meta+Z** (the Windows key and Z). A "Listening..." popup shows.
2. Say one of these (within 5 seconds):
   - **"Bass, goodnight"**: the PC goes to sleep.
   - **"Bass, kill frequency"**: the PC shuts down after a **10 second countdown**. Any key, a click, the *Cancel* button, or tapping Meta+Z and saying **"Bass, cancel"** stops it. Steam is closed properly first.
   - **"Bass, open Deadlock"**: opens Grimoire, presses **Launch Modded** and skips Steam's shader step. Add **"vanilla"** for no mods, or **"with shaders"** to let Steam finish them.
   - **"Bass, open ..."** and any Steam game, CurseForge or Prism modpack, Discord, Spotify, Zen, Steam or Grimoire. "Play", "launch" and "start" work too.
   - **"Bass, open Minecraft"**: with several packs a **Which one?** list comes up and Bass keeps listening. Say a name, part of one or its number, or click it. If you say the pack straight away ("Bass, open The Great Work"), there is no list.
3. A low ding means Bass understood. "Didn't catch that" means it didn't: just tap again.

- **Discord can't hear you while Bass listens** (only for those few seconds).
- **grandMA3:** "Bass, kill frequency" refuses while grandMA3 is open and tells you to save your show and close it first. (A terminal where you set `WINEPREFIX` to the MA3 folder counts as MA3 open too.)
- **Teach Bass your voice:** Control Center, **Extras**, *Teach Bass your voice* (or `bass voice teach`). Say each phrase three times, about two minutes. Bass keeps the wrong words it hears for yours and deletes the recordings. For one name: `bass voice teach "The Great Work"`. Sleep and shut down never loosen. `bass voice teach forget` undoes it.
- **What Bass knows:** it looks at what is installed each time you tap, so new packs work at once. `bass voice games` lists it, and `bass voice open <name>` does the same by typing.
- **CurseForge packs:** the Minecraft launcher opens on that pack, and you press **Play** there. A pack you have never started has to be started from CurseForge once.
- **Robot vacuum (Tapo):** run `bass voice vacuum setup` once. If it is cleaning when you tap, it pauses until Bass is done listening. The RV20 Max Plus works on firmware 1.0.7 but not on 1.3.0. `bass voice vacuum forget` removes it.
- Everything runs on your PC, nothing goes online, and Bass only listens after you tap the key.
- **Turn it off:** Control Center, **Extras**, untick *Voice control* (or `bass voice off`; `bass voice on` brings it back).

### Sounds, icons and screens

- **Bass sounds:** Bass Boost on/off, Show Mode, a game starting, a saved replay and Bass hearing a voice command each have a short sound of their own (`bass-boost-on`, `bass-boost-off`, `bass-show-mode`, `bass-game-start`, `bass-replay-saved`, `bass-voice-ok`).
- **Check sounds:** Control Center, **Extras**, *Check sounds* (or `bass sound check`) plays every sound once, in turn, and shows which file each one comes from. Swap any of them with `bass sound set <event> ~/my-sound.ogg`; `bass sound reset` undoes it.
- **New look:** Bass icons in the Control Center and popups, a new boot splash, login screen, lock screen and Plasma start-up.

## 11. New in Bass 1.4

1.4 is about performance. Extra speed settings switch on when a game starts and off when it ends. Nothing new runs all the time.

**Spotify comes with Bass.** Open Spotify from the app menu: the first time it downloads the Spotify app, then keeps it up to date. It plays on your GoXLR **Music** fader.

### Getting 1.4

1.4 is part of Bass 1.6 now: get 1.6 (section 12).

### While you play

This happens for games that start through Bass (Control Center, **Games**, *Put every game through Bass*):

- **Gaming scheduler:** the processor favours the game.
- **Steady GPU clocks:** competitive games only (CS2, Deadlock, ...).
- **Tearing allowed:** competitive games only, and only shows when FPS is above the screen's refresh rate. Bass can check your driver with `drm_info`, which is optional; without it Bass assumes tearing works.
- **Background tasks paused:** file search, backups, reminders and cleanup wait until you quit.
- **Ping stabiliser:** only if your line needs it.
- **Case fans** ramp up earlier, then return to your BIOS curve.
- **Game first:** Discord, the browser and updaters give way to the game.
- **Fast Windows sync (NTSync)** and a bigger shader cache that survives game reinstalls.
- **Proton retry:** if a game crashes right at start, Bass tries the other Proton once, keeps it if that works, and always tells you.

The scheduler, GPU clocks, paused tasks, ping stabiliser and fans are part of **Bass Boost**, so they need it on for that game.

The login screen after a restart now looks like the lock screen: the same picture, font and mouse pointer.

7.1 surround sounds cleaner: loud scenes are mixed more gently so they are not squashed, and the deep rumble channel is no longer bent through the virtual head. Stereo games are no longer spread into the back speakers, but a game that only makes stereo sounds best with 7.1 turned off for that game (in the game-start window, or Control Center, **Games**). Since 1.5 Bass switches such a game to stereo by itself (section 12). If 7.1 was already on, the change arrives the next time you log in.

Scene wallpapers (Wallpaper Engine) render better: 3D objects, glow and moving characters now show properly. Your wallpaper carries over by itself at the next login; if it didn't, pick your wallpaper again (right-click the desktop, *Configure Desktop and Wallpaper*). The new wallpaper plugin pauses only for fullscreen games, so play in fullscreen or borderless mode to save the graphics card.

### New in the Control Center

- **Speed & screens**, *While you play*: one line per item above, with a green dot for on. A *Clean up* button appears if shader caches pass 20 GB.
- **Network**, *Ping while you play*: what the ping stabiliser will do and your last line test. Bass tests the line by itself, when it is quiet, and again after 90 days or if the link speed changes. A test uses up to about 1.25 GB of data. *Measure again* repeats it.
- **Games**, pick a game, *Speed*: Gaming scheduler, Steady GPU clocks, Allow tearing (Automatic, On, Off) and Fast Windows sync.
- **Games**, *Measure*: play the game 3 times, the same map or route each time. You get a Before and After table and an honest verdict ("No clear difference" means exactly that).
- **Extras:** the Discord answer and what the fans do.
- **Mouse:** straighten your swipe, pick a speed curve, open Piper.

### Mouse tuning (G703)

1. Control Center, **Mouse**, *Set up straightening*. **Log out and back in once.**
2. Open **Mouse** again, click the box, and swipe left and right 10 times. *Apply*, or *Undo* if it feels wrong.
3. Speed curve: **Flat** (recommended), **Gentle** or **Classic**. Most shooters read the mouse directly, so this changes the desktop more than CS2 or Deadlock.
4. *Open Piper* sets DPI and polling rate. It is stored in the mouse.

Set it once over the receiver and once with the cable. The angle and curve are fixed and the same in every game; Bass never reads the game or moves the mouse for you. Whether straightening also reaches games that read the mouse directly is one of the things to check on your PC.

### Discord screen share

It can't use the graphics card on Linux yet, so there is no switch for it. Bass lets the stream drop frames before your game does. Pick **1080p / 30 fps** once in the share window (720p / 30 fps without Nitro); Vesktop remembers it. For real streaming or recording use OBS.

### Choices Bass made for you

- Steady GPU clocks used to be on for every game. Now only competitive games get them, because in story games they just add heat and noise. You can change it per game.
- The ping stabiliser can't stop someone else in the house from raising your ping; only the router can.
- Only the case fans change. The CPU and graphics card fans keep their own curves.
- Some first-run stutter still comes back after an NVIDIA driver update. No setting stops that.
- Mouse straightening uses a setting meant for trackballs, on your mouse only. A future update could take it away; Bass will say so, and what to do then is your call.

### What to try first

1. Open **Speed & screens** and look at *While you play*.
2. Play your usual game. If anything feels worse, switch that one item off on the **Games** page.
3. *Measure* Deadlock or CS2 to see if it helped.
4. Try the **Mouse** swipe test.
5. Go through check **D14** in `docs/RELEASE-CHECKS.md` when you have an evening.

## 12. New in Bass 1.5

1.5 is about measuring and fine-tuning. Bass can now find a game's best speed settings by itself, tell you why a game stuttered, and the 7.1 headphone sound is cleaner. Nothing new runs all the time: the new watchers run only while a game runs.

### Getting 1.6 (it includes 1.5)

- **Fresh install:** download the newest ISO (`bass-1.6-x86_64.iso`) and follow steps 1 to 6.
- **Upgrade a PC that runs 1.2 to 1.5** (keeps everything). This also replaces the test builds 1.3.5 and 1.3.6, and the voice test version of 1.5.
  - If you set up the signing key (`docs/SIGNING.md`): Control Center, **Updates**, *Update now*.
  - If not: download **bass-packages** from the newest green run (like step 1, but the **bass-packages** artifact), unzip it, then in that folder:
    ```
    mkdir pkgs && tar -C pkgs -xf bass-packages.tar
    sudo pacman -Syu
    sudo pacman -U pkgs/bass-meta-*.pkg.tar.zst pkgs/bass-cli-*.pkg.tar.zst pkgs/bass-settings-*.pkg.tar.zst pkgs/bass-branding-*.pkg.tar.zst pkgs/bass-controlcenter-*.pkg.tar.zst pkgs/bass-welcome-*.pkg.tar.zst pkgs/bass-voice-model-*.pkg.tar.zst pkgs/bass-hrtf-*.pkg.tar.zst pkgs/wallpaper-engine-kde-plugin-captsilver-*.pkg.tar.zst
    ```
    Answer **Y** when pacman asks.
- Then **restart** the PC. The 7.1 changes arrive at that first login.

### Find best settings

Control Center, **Games**, pick a game, **Save**, then *Find best settings*. The game has to start through Bass (*Put every game through Bass*).

- **What to do:** just play the game the way you normally do, the same kind of thing each time (the same map or route is best). Play at least 90 seconds each time, or the play does not count.
- **How long:** about **18 plays**. First it measures your current settings for 3 plays. Then it changes **one setting per play** and tries each change for 3 plays: the gaming scheduler, steady GPU clocks, fast Windows sync (NTSync) and the FPS cap. It can be fewer or a few more plays, depending on your settings. The page shows what is being tested and how many plays are left.
- **Boost already on:** if Bass Boost was already on when the game started (you turned it on, or another game did), that play does not count. After 3 such plays in a row Bass tells you. Turn Boost off and play again.
- **When it is done**, a popup and the Games page say what happened, for example: *Kept: NTSync off (1% low +6%). Unchanged: gaming scheduler, steady GPU clocks, FPS cap.* **Kept** settings clearly helped and are now saved for that game. "1% low" is how smooth the slowest moments are; "average" is the average frame rate. **Unchanged** means no clear gain, so your setting stays. "Nothing" kept means your settings were already the best.
- **Stop:** *Stop finding best settings*. Settings Bass already kept stay.
- **Changing the game's other settings meanwhile** (Boost, overlay, start-window choices) mixes setups between the tests. Start it again for a clean result.
- *Measure* and deleting a game's results wait until it is done or stopped.

In a terminal: `bass tune <app id>`, `bass tune status`, `bass tune cancel <app id>`.

### Second-monitor HUD with Discord

With two monitors, every game that starts through Bass gets a slim strip along the top of the other monitor: FPS, 1% low, processor and graphics card temperature, ping, and a line of the last 10 seconds (a peak is a stutter). Discord opens below it, and goes back to where it was when the game ends.

- **Ping** is the ping to the internet (1.1.1.1), not to the game's own server; games don't tell that.
- **Switch it off:** Control Center, **Speed & screens**, *Show FPS, temperatures and ping on the second monitor while a game runs*, or *Put Discord below them*.
- The FPS come from MangoHud, which Bass then loads into the game without showing it. If a game ever refuses to start with it, switch the HUD off and tell Claude which game.

### Monthly disk check

On by itself. About once a month Bass reads every file on the system drive and compares it with its checksum, so damage shows up while a backup still has the good copy. It waits for games, Bass Boost and Show Mode to end, and pauses when one starts. You only hear from it if it finds something: a notification, and a red bar in Control Center.

- Last result: `cat /var/lib/bass/disk-check` (`ok` or `bad`, then the time in seconds).
- Switch it off: `sudo systemctl disable --now bass-disk-check.timer`.

### Less sound delay in games

On by itself. While a game runs, sound is passed on in blocks of 5 ms (competitive games 3 ms) instead of 21 ms. If a game crackles, Bass notices within half a minute, goes back up a step, and remembers that for the game. Off: Control Center, **Sound**. *Reset* a game to let Bass try low again.

### Prepare game

Control Center, **Games**, pick a game, *Prepare game*. Bass builds all its shaders now, with the whole processor, so they don't make the first matches stutter. It goes on when you close the window, and stops when you start a game.

- It uses the recordings Steam has of the game. Steam, Settings, Downloads, *Shader Pre-Caching* has to be on, and the game played or downloaded with it once.
- After a graphics driver update, or when there is more to build, the page says so. Press it again.

### VR (Quest 2)

Control Center, **Extras**, *VR*, *Set up* (once, about 1 GB; it also signs this PC in to Tailscale if it is not yet). Then in the headset:

1. Meta store: install **WiVRn**.
2. Turn on developer mode for the headset: Meta Horizon app on the phone, the headset's settings, *Developer Mode*.
3. For Wi-Fi: **Tailscale** is not in the Meta store. Plug the headset in with USB, download the APK from <https://pkgs.tailscale.com/stable/#android>, run `adb install` with that file, allow it in the headset, open Tailscale there (Library, *Unknown sources*) and sign in with the same account.

**With the USB cable** (best picture, and the way to find out how VR runs): plug it in, *Turn on with the USB cable*, press connect at the headset in WiVRn's window on the PC.

**Over Wi-Fi:** *Turn on (Wi-Fi)*. In WiVRn in the headset add a server with the address the page shows, and type the number the PC shows (first time only). Then *Check the connection*:

- **Direct:** the headset and the PC talk straight to each other. Good.
- **Through the internet:** the building's Wi-Fi keeps devices apart. VR will not be playable this way; use the cable, or a router of your own.

What Bass does while it is on over Wi-Fi: only your own Tailscale devices reach WiVRn, never the building's network. VR packets are marked as urgent. The ping stabiliser is off, or it would squeeze the picture.

- **The mark is a request.** The building's Wi-Fi decides whether it listens, and it can't make room when neighbours fill the air. Blurry or stuttering: lower the bitrate in WiVRn's settings (from 50 to 30 Mbit/s).
- SteamVR is not needed. Games need Proton 9 or newer. WiVRn says itself that it is less polished on NVIDIA cards: leave its picture size at the default.
- Closing WiVRn's window on the PC turns everything off again.

In a terminal: `bass hud`, `bass audio delay`, `bass prepare <app id>`, `bass vr`.

### Automatic overclocking

Control Center, **Speed & screens**, *Find the best speed*. Bass finds out how far your own processor and graphics card go, and keeps what is really stable and faster. Sources and details: `docs/OVERCLOCK.md`.

- **Before:** save your work, close everything, make a backup (Control Center, **Backups**). In the BIOS, leave Precision Boost Overdrive and Curve Optimizer on **Auto**. Turn on XMP if *Memory* on the same page says so; that gives more than any of this.
- **How long:** about 4 hours. Best overnight. Don't use the PC meanwhile.
- **The PC can freeze and restart by itself, more than once.** That is how it finds the limit. It goes on by itself, also at the login screen. Frozen for more than 3 minutes: hold the power button, then turn it on again.
- **Afterwards** the settings are on by themselves at every start and after sleep. *Turn off* goes back to stock at once.
- **If the PC ever freezes in a game:** Bass sees that at the next start and eases the settings a little when the PC logged a hardware error, or when it happens twice in a day. Three times in a day turns them off.
- **If Bass does not start any more:** let it try 3 times; then Bass leaves the settings off by itself. Or in the boot menu press `E` on the Bass entry, add ` bass.oc=off` to the end of the `cmdline:` line, and start it with F10 (the menu has no editor with Secure Boot on).
- Nothing is written to the BIOS or the graphics card. Turning the PC off and starting another system has you at stock.

In a terminal: `bass oc start`, `bass oc status`, `bass oc stop`, `bass oc on`, `bass oc off`, `bass oc reset`.

### Find stutter causes

Control Center, **Games**, pick a game, tick *Find stutter causes*, **Save**. From then on Bass watches every play of that game (it has to start through Bass). After a play, the Games page shows **Stutter causes (last play):**, or run `bass game report <app id>`.

Each line is one stutter: the time, how long the slow frame took, and what else was going on at that moment. For example `Spike at 21:14:07 (85 ms): disk busy`. The words you can see:

- **disk busy**, **memory nearly full**, **CPU busy**: the PC was short of that.
- **a program name using N cores**: something else was taking the processor. `fossilize_replay` is Steam building shaders in the background.
- **the game building shaders**: the game was preparing new effects. This goes away the more you play.
- **timer ... started**: a scheduled background job began.
- **no outside cause found (likely inside the game)**: nothing on your PC explains it.

It shows the 10 worst stutters. In a very long play only the last 2 hours are checked, and the report says from when.

### Cleaner 7.1

- **A better head model** (the **Neumann KU100** dummy head), so sounds are placed more cleanly. It switches over at your first login after the upgrade, with one short restart of the sound. If Discord was already open and can't find your mic, quit it and start it again. To check: `bass audio hear status`.
- **The deep rumble channel** now carries only deep bass, no more voices or other middle sounds.
- **Stereo-only games switch to stereo by themselves.** A game that only sends stereo is moved to the stereo sound a few seconds after it starts. This happens once: if you move it back, it stays where you put it.
- **One limit:** a game that sends 7.1 but puts sound only in the front speakers still sounds narrow, because Bass can't tell. Turn *7.1 surround* off for that game (Control Center, **Games**).

### Choices Bass made for you

- Find best settings changes one setting per play, so it knows what made the difference.
- *Stop* keeps what was already kept.
- Your own change always wins: if you change a setting while Bass is testing it, Bass leaves yours.
- Bass never changes frame generation, the DLSS setting or tearing for you.
- There is no head model to choose: it is the KU100 whenever it is installed.
- No game has a built-in benchmark that Bass could start by itself yet, so you play.

## 13. Ultrawide: smoothest and sharpest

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
   sudo pacman -U pkgs/wallpaper-engine-kde-plugin-captsilver-*.pkg.tar.zst pkgs/joycond-git-*.pkg.tar.zst
   ```
   They replace the hand-built ones. Since 1.4 the wallpaper plugin is a new package that takes the place of the old `wallpaper-engine-kde-plugin-git`: answer **Y** when pacman asks to remove it.
4. Log out and back in. If a wallpaper misbehaves afterwards, run `bass wallpaper reset`.

## 14. If something goes wrong

- **It won't boot:** the **Bass Boot Report** screen appears. Take a photo and send it to Claude. Press **3** for a repair terminal.
- **It stops very early and says "root account is locked":** the boot stopped before Bass started (in the initramfs). The Bass Boot Report is printed just above that line: take a photo and send it to Claude. To repair, boot the USB stick and run `bass rescue list` (or `bass rescue chroot`).
- **Black screen or no desktop at all:** boot the USB stick, open a terminal and run `bass rescue list`. Send Claude a photo.
- **Anything else:** photo or copy-paste the error and send it to Claude.

The full test list is in `docs/RELEASE-CHECKS.md` in the repo.

## 15. New in Bass 1.6

1.6 is the voice update. Get it with the steps in section 12.

- **"Bass, open ..."** opens games, modpacks and apps. **"Bass, open Deadlock"** starts it modded from Grimoire and skips Steam's shader step. The full list is in section 10, under *Talk to Bass*.
- **Which one?** If several things fit, or Bass only half heard you, it shows a numbered list and keeps listening.
- **Teach Bass your voice** opens by itself once, at the first login after the update. Press **Start** and say each phrase three times (about two minutes), or press **Not now** and do it later from Control Center, **Extras**. Discord is muted only while the lessons run.
- **The robot vacuum** pauses while Bass listens, once you have run `bass voice vacuum setup`.
