# Bass — design

*2026-12-12. Status: **approved by owner.** Next: build plan for Bass 1.0.*

## What it is and why

Bass is a personal Arch-based Linux distribution for the owner's desktop PC (Ryzen 7 5700X, 32 GB RAM, NVIDIA RTX 4070, Gigabyte B550I AORUS PRO AX, currently running Nobara with KDE Plasma). It ships as a bootable, installable ISO with its own name, logo and installer.

Why: the owner wants an OS that is *theirs* — built and branded by them — and tuned hard for gaming on this exact machine. Their pain points on Nobara are (1) non-native apps being hard to get running and (2) things feeling slow. Bass addresses what an OS can address: easy access to almost any Linux app (Arch repos + AUR), a pre-configured Wine/Proton stack, CPU-optimized packages and a gaming kernel, and one-click tuning.

Known limit, stated up front: the biggest slowdown on this PC is likely NVIDIA's DirectX 12 performance under vkd3d-proton. That is a driver/translation-layer issue that Bass cannot fix; Bass should make it easy to stay on the newest driver and Proton versions so fixes arrive as soon as they ship.

## Goals

- Boots and installs from a "Bass" USB stick, with Bass branding throughout (boot screen, logo, wallpaper, theme, OS name in system info / fastfetch).
- Gaming-first performance on a 5700X + 4070.
- Ships with: Steam, Discord (via Vesktop), Zen Browser, Proton, Proton-GE, Wine, MangoHud, ProtonUp-Qt.
- Runs grandMA3 onPC well enough for **programming at home** (not live show output).
- Features chosen by the owner:
  1. **Bass Boost** — one toggle for maximum gaming performance.
  2. **Undo button** — automatic snapshots before every update, bootable from the boot menu.
  3. **Faster Windows games** — NTSYNC, gaming scheduler, Zen 3–optimized packages.
  4. **MangoHud + ProtonUp-Qt** preinstalled and preconfigured.
  5. **Better Discord** — Vesktop (better Wayland screen-share with audio).
  6. **Show Mode** — one toggle that prepares the PC for grandMA3 programming.
  7. **GoXLR Mini support** — full control of the owner's TC-Helicon GoXLR Mini.
  8. **Custom microphone options** — a pro-grade, owner-tunable mic chain (owner is an audio engineer).
  9. **Security stronger than a default Windows install, with no noticeable performance cost.**
  10. **Less stutter** — shader cache, zram, automatic process priorities.
  11. **OBS** — preconfigured for NVENC, with GoXLR channels as separate tracks.
  12. **Bass Control Center** — one app for all Bass settings.
  13. **Welcome app** — first-boot setup.
  14. **Real backups** — automatic, off-drive.
  15. **Boot sound** — a short bass hit at startup.
  16. **Ultrawide support** — owner's main monitor is 21:9; secondary monitors possible.
  17. **Better Ethernet** — lower latency spikes, faster downloads, more stable connection, within what the PC can control.
  18. **Terminal ("console")** — a good terminal for commands, preinstalled and themed.
  19. **Mod tools** — Grimoire (Deadlock mods) and CurseForge preinstalled.
  20. **Wallpaper Engine** — owner's Steam Wallpaper Engine wallpapers working as the KDE desktop background.
  21. **Extra gaming boosts** — hardware checks, NVIDIA-specific fixes, game profiles, frame generation.
  22. **Hear-better audio** — clean signal path, headphone virtual surround, headphone correction EQ, game focus preset, per-app routing presets.
  23. **Fan control** — fan curves and temperature monitoring.
  24. **Auto-cleanup (asks first)** — monthly cleanup suggestion, nothing deleted without owner's OK.
  25. **Startup the owner's way** — chosen apps start ready at login.
  26. **Reliable sleep and wake** — NVIDIA suspend fixes.
  27. **Discord game status** — "Playing X" for Proton games too.
  28. **Bass sound theme** — custom system sounds matching the boot sound.
  29. **Webcam settings** — Cameractrls for locking exposure/white balance/gain and forcing best resolution/fps.
  30. **Nintendo Switch controller support** — owner's PowerA wireless Pro-style controller first; official Pro Controller/Joy-Cons (original and Switch 2) too.
  31. **App menu + taskbar** — a bottom panel like the owner's current setup: searchable app menu, pinned apps, open windows, tray.
  32. **Anti-cheat / ban safety** — Bass never does anything that looks like cheating.
  33. **Boot crash report** — a readable, photo-friendly report on screen whenever Bass fails to boot.

## Non-goals

- Writing a kernel or OS from scratch.
- Compiling every package locally (rejected approach 3).
- Fixing NVIDIA's DX12/vkd3d-proton performance gap.
- Live show output from grandMA3, or MA USB hardware (command wings, onPC nodes) — not expected to work under Wine and not required.
- Support for other people's hardware beyond "it'll probably install." (The installer USB may still be handed to friends, best-effort.)
- Laptop features (battery tuning, etc.).

## Anti-goals (would count as failure even if it "works")

- The owner gets banned in an online game because of something Bass did.
- An update leaves the PC unbootable with no way back. The undo button must work from the boot menu without a live USB.
- The installer wipes a drive the owner didn't choose. (Owner has no important files on the Nobara drive, so wiping it is fine.)
- Games run slower than they do on Nobara today.
- Bass needs hand-fixing after every update.
- A security feature costs noticeable gaming FPS, or gets turned off because it's annoying.
- Bass trades security for speed (e.g. disabling CPU vulnerability mitigations, a common "gaming tweak").

## Constraints

- Hardware (confirmed from owner's screenshots): Ryzen 7 5700X, 8 cores/16 threads (Zen 3 → supports x86-64-v3, **not** v4/AVX-512, no integrated GPU); 32 GB RAM; RTX 4070 (Ada → NVIDIA open kernel modules supported); Gigabyte B550I AORUS PRO AX (Mini-ITX, Realtek 2.5GbE, iTE I/O chip for sensors/fans, Wi-Fi model varies by board revision).
- Displays: MSI MAG301CR2, 2560×1080 21:9 curved, primary, on DisplayPort; Philips 221V8LB, 1920×1080, secondary.
- Audio: TC-Helicon GoXLR Mini; Sennheiser HD 280 PRO headphones (closed-back).
- Controller: PowerA wireless (Bluetooth) Pro-style controller for the original Nintendo Switch (third-party; USB cable is for charging).
- grandMA3 onPC officially supports only Windows 11 and macOS. The owner programs on **2.4.2.2** and could not get it running on Nobara. No public report confirms 2.4.2.2 under Wine. Earlier, 1.9.2.2 broke under Wine in its signature-checking (wintrust) code where 1.8.8.2 worked; 2.4.2.2 may hit the same wall. MA3 also wants administrator rights, OpenGL 4.1, and "no sleep / no screen saver" power settings.
- **MA3 test skipped by owner's choice.** MA3 on Bass is best-effort; if 2.4.2.2 won't run after a reasonable effort (Wine staging, Proton-GE, Bottles, needed winetricks components), the owner picks a fallback afterwards: a small Windows partition for MA3 alongside Bass, or programming MA3 on another machine.
- The owner builds and maintains this themselves; anything clever must stay understandable.

## Approaches considered

1. **Real installable Bass ISO on top of CachyOS's optimized repositories — CHOSEN.** archiso builds the ISO; CachyOS's x86-64-v3 repos and gaming kernel supply the speed; a small Bass package repository adds everything Bass-specific. Real-OS feel, near-maximum speed, modest effort. Trade-off: depends on CachyOS's package servers for the optimized packages.
2. **Plain Arch + "Bass-ify" script.** Fastest to build and easiest to fix, but no Bass ISO/installer and no optimized packages by default — doesn't feel like the owner's own OS. Rejected.
3. **Compile everything locally for the 5700X.** Maximum ownership, but days of compile time on the 5700X, recompiles on every update, and negligible speed gain over 1. Rejected.

## How it's built (decided)

- **Base:** Arch Linux, built with **archiso** into a bootable ISO named Bass.
- **Optimized packages:** CachyOS repositories at the **x86-64-v3** level, layered in front of standard Arch repos.
- **Kernel:** CachyOS gaming kernel (BORE scheduler), new enough to include **NTSYNC** (Linux 6.14+), with the ntsync module loaded at boot.
- **GPU:** NVIDIA open kernel modules, latest stable driver, Wayland-ready configuration (KMS enabled). Use CachyOS's **prebuilt** NVIDIA module package matched to the CachyOS kernel rather than DKMS, so a kernel update can't leave the PC without a working GPU driver because a module failed to compile. (DKMS only where unavoidable, e.g. it87.)
- **Reuse CachyOS's own tuning, don't duplicate it:** CachyOS already ships settings packages (sysctl tweaks, zram, process-priority rules, NVIDIA and split-lock settings). Bass builds on those and only adds what's missing, so two tools never fight over the same setting.
- **Package signing:** every Bass package is signed with the owner's pacman key; the private key is stored offline/backed up, because whoever holds it can push updates to the PC.
- **Bass repository:** a small pacman repo the owner controls, holding Bass-specific packages:
  - `bass-branding` — logo, boot splash, wallpapers, theme, os-release name "Bass", fastfetch logo.
  - `bass-boost` — the Bass Boost toggle.
  - `bass-showmode` — the Show Mode toggle + grandMA3 Wine setup/launcher.
  - `bass-snapshots` — snapshot/rollback configuration.
  - `bass-meta` — pulls in the full default app set.
- **Installer:** a graphical installer on the ISO (Calamares, as used by CachyOS/EndeavourOS), Bass-branded, defaulting to Btrfs.
- **Desktop:** KDE Plasma on Wayland. Owner asked for "whichever is best for performance." In fullscreen games both KDE and Hyprland get out of the way, so in-game FPS is effectively the same; KDE's NVIDIA support is the most mature, which means fewer stutters and glitches, and it has solid VRR/HDR. Hyprland's only edge is lower idle RAM. Bass Boost disables KDE effects while gaming. *(Claude's call.)*
- **Install target:** Bass **replaces Nobara** on the owner's drive (owner's decision). Owner confirms no important files, so no pre-install backup. Test-boot the Bass USB in live mode first to confirm Ethernet, Bluetooth, GoXLR, audio and the 4070 work before wiping.
- **Games are re-downloaded** after install (owner's choice).
- **Rescue USB:** the Bass USB stick stays as a rescue drive (live mode + `bass rescue` to repair the installed system).

## Feature behavior

**Bass Boost** — a tray/menu toggle and a `bass-boost on|off` command. On: CPU governor to performance, NVIDIA set to prefer maximum performance, GameMode active system-wide, non-essential background services paused, desktop effects reduced. Off: everything restored. Games can also trigger it automatically via GameMode.

**Undo button** — Btrfs root with automatic snapshots taken before and after every package update. Snapshots appear as boot-menu entries, so a broken update is undone by picking the previous snapshot at boot. Keep a sensible rolling number (e.g. last 10). **Kernel must roll back with the snapshot:** kernels live outside the Btrfs root, so the bootloader setup has to keep each snapshot's matching kernel (e.g. Limine + snapshot sync, as CachyOS does); otherwise rolling back gives a kernel/module mismatch that won't boot.

**Faster Windows games** — NTSYNC enabled; Proton-GE installed by default and kept fresh through ProtonUp-Qt; Steam set up to use it; shader pre-caching on.

**MangoHud** — installed with a Bass-themed default overlay (FPS, frametime, CPU/GPU temps and load), toggled with a hotkey; off by default.

**Discord** — Vesktop instead of the official client. **Note:** Vesktop is a third-party client; Discord's terms technically disallow modified clients. Discord isn't known to ban for it, but it isn't zero-risk, which matters given the owner's ban-safety goal. Owner chose Vesktop; Nitro perks work in it.

**Show Mode** — a toggle and `bass-showmode on|off`. On: no sleep, no screen blanking or screen saver, performance governor, notifications silenced. Also provides a "grandMA3" app-menu entry that launches MA3 in its own pre-configured Wine prefix with the right dependencies, plus an "Install grandMA3" helper that takes the owner's downloaded MA3 Windows installer and sets it up. Ships notes on which MA3 versions are known to work under Wine.

**GoXLR Mini** — TC-Helicon offers no Linux support, so Bass ships the community GoXLR Utility (`goxlr-utility` + its UI, from the AUR), which gives full Mini control similar to the official app: faders, routing, mic profiles, effects. The daemon autostarts at login and restores the owner's profile. Kernel-side audio support for the GoXLR is already in mainline kernels, so no extra driver. The GoXLR's channels (System, Game, Chat, Music, Sample, etc.) appear as normal PipeWire devices; Bass sets sensible defaults (Steam/games → Game, Vesktop → Chat, browser → System/Music).

**Custom microphone options** — two layers, both fully adjustable:
- *Hardware layer (primary):* the GoXLR Mini's onboard mic DSP (gate, compressor, EQ, de-esser) via GoXLR Utility. Zero CPU cost, zero added latency. Owner's mic profiles are stored and backed up with Bass's config.
- *Software layer (optional, on top):* EasyEffects on PipeWire with LSP plugins, for what the GoXLR doesn't do: full parametric EQ, multiband compression, limiter, AI noise suppression (RNNoise/DeepFilterNet), and per-app output processing. Ships with a neutral starter preset; the owner builds their own.
- *PipeWire tuned for audio work:* 48 kHz default, low-latency buffer (quantum) settings, real-time scheduling for audio, and a quick toggle between "low latency" and "safe" buffers.

**Security** — rule: only protections with near-zero runtime cost are on by default.
- *Firewall* (firewalld or ufw): block all incoming connections by default, with exceptions only for what's needed (Steam Remote Play / LAN, Discord, MA3 networking when Show Mode is on). No SSH or other servers running.
- *Secure Boot with Bass's own keys* (sbctl): the PC only boots a Bass kernel and bootloader signed by the owner. Zero runtime cost. **Must enroll Microsoft's keys alongside Bass's** (sbctl's Microsoft option): the RTX 4070's firmware is Microsoft-signed, and removing those keys can give a black screen at boot. Every snapshot's kernel must also be signed so rollback still boots.
- *AppArmor* with standard profiles for network-facing apps; Steam/Proton/Wine left unconfined so games never break.
- *Sandboxed internet apps:* Zen Browser installed as a Flatpak so a compromised browser can't read the rest of the home folder. Steam stays native (Flatpak Steam is less reliable for games). Vesktop stays native so Discord game status works (a sandbox would block it).
- *Browser:* uBlock Origin preinstalled in Zen, which blocks malicious ads and also makes pages lighter.
- *Kernel:* CPU vulnerability mitigations stay **on**. Safe hardening settings with no gaming impact (hide kernel addresses, restrict kernel logs, restrict unprivileged BPF, etc.) applied via sysctl.
- *Safe AUR:* AUR packages are uploaded by anyone and have had malware slipped in before. Bass's default AUR packages (GoXLR Utility etc.) come pre-vetted through the Bass repo; the AUR helper is set to always show the build script before installing anything new.
- *Wine/MA3 isolation:* MA3 runs in its own Wine prefix with no access to the rest of the home folder beyond a "Shows" folder. (Wine maps the whole filesystem by default, so this means removing that drive mapping and running MA3 inside a sandbox such as bubblewrap.) Note: anything run under Wine can still act as the user, so only install Windows software from official sources.
- *Updates:* a weekly update reminder; updates are safe to take thanks to the undo-button snapshots.
- *Optional — full-disk encryption (LUKS2):* protects data if the PC is stolen. Small but real cost on disk-heavy loading (AES is hardware-accelerated on the 5700X). Offered as an installer checkbox, off by default.
- *Honest limit:* the biggest real-world risks are phishing, Discord scam links, cracked games and random scripts pasted from the internet. No OS fixes those.

**Less stutter** — NVIDIA shader disk cache raised well above the default size (so compiled shaders aren't evicted and recompiled mid-game); Steam shader pre-caching on; zram compressed swap instead of a slow disk swap; ananicy-cpp (or equivalent) with rules that give games and audio priority over background apps. All on by default.

**OBS** — OBS Studio preinstalled with NVENC (RTX 4070 hardware encoder) as the default encoder, so recording/streaming costs almost no game FPS. A starter profile records each GoXLR channel (Game, Chat, Music, System, mic) to its own audio track for mixing later. Owner tunes bitrate, scenes, etc. themselves.

**Bass Control Center** — a single Bass-branded settings app, the front door to everything Bass-specific:
- Toggles: Bass Boost, Show Mode, PipeWire low-latency/safe buffers.
- Snapshots: list, create, and restore (restore = set default and reboot).
- Backups: status of last backup, "back up now," choose destination.
- Updates: check, update (snapshot taken automatically), changelog.
- Security: firewall on/off + open ports list, Secure Boot status, encryption status.
- Shortcuts: open GoXLR Utility, EasyEffects, MangoHud config, ProtonUp-Qt.
- Also available as `bass` on the command line (e.g. `bass boost on`), so the Control Center is a front end to the same scripts.

**Welcome app** — runs on first login after install (and can be reopened from the Control Center). Steps: Bass intro → sign in to Steam → Discord (Vesktop) → pick GoXLR profile / confirm it's detected → choose backup destination → grandMA3 install helper (optional) → done, with a pointer to the Control Center.

**Real backups** — snapshots live on the same drive, so Bass also does true backups: automatic weekly backup of the home folder (plus Bass config, GoXLR profiles, EasyEffects presets, MA3 show files) to an external drive or a cloud destination the owner picks in the Welcome app. Incremental and deduplicated (e.g. Borg/Restic with a simple GUI like Vorta or Pika Backup). Excludes Steam game installs by default (re-downloadable). Control Center warns if the last good backup is older than two weeks.

**Boot sound** — a short, original bass hit played once when the desktop loads after boot (not on every unlock). Volume follows system volume; can be turned off in the Control Center.

**Ultrawide (21:9)** —
- *Display setup:* native resolution and highest refresh rate auto-detected; 21:9 screen set as primary. VRR (G-Sync Compatible/FreeSync) on in KDE when the monitor supports it; HDR offered in the Welcome app if supported. A "Display" step in the Welcome app confirms resolution, refresh, VRR, and which screen is main.
- *Boot and login:* boot splash, login screen, and wallpapers ship in 21:9 (3440×1440 and 2560×1080, the owner's MAG301CR2) as well as 16:9 (1920×1080 for the Philips), so nothing is stretched or letterboxed.
- *Desktop:* KDE custom tiling layouts preset for ultrawide (e.g. thirds, and 25/50/25 with a centered main window), bound to keyboard shortcuts.
- *Games:* most modern games support 21:9 natively. For games that don't, Bass includes gamescope, set up so a game can be run in a centered 16:9 window, stretched, or at a custom ultrawide resolution from a Steam launch option, plus a Control Center/`bass` helper that writes that launch option for a chosen game. Bass also links PCGamingWiki's ultrawide fixes (community patches for specific games). Windows-only ultrawide patchers (e.g. Flawless Widescreen) aren't supported.
- *Overlays:* MangoHud and OBS defaults positioned and sized for 21:9 (overlay in a corner, not stretched; OBS canvas matches the monitor's native resolution).

**Better Ethernet** — honest limit: ping to game servers is set mostly by the ISP, the route and the router; the PC can't lower it. What Bass does:
- *Congestion control:* TCP BBR with the fq queue discipline, for faster, steadier Steam/game downloads and uploads.
- *Lag spikes under load:* CAKE (or fq) on the PC's outgoing traffic, so an upload (OBS stream, Discord video, cloud backup) doesn't spike game ping. Real bufferbloat fixes for downloads need SQM on the router; the Control Center links a bufferbloat test and notes this.
- *NIC tuning:* Energy-Efficient Ethernet off (a common cause of latency spikes and dropouts), interrupt coalescing tuned for low latency, larger network buffers. Applied automatically per detected network chip.
- *Driver choice:* Bass detects the Ethernet chip. For Realtek 2.5G chips it offers the vendor r8125 driver if the in-kernel driver misbehaves; Intel I225-V/I226-V gets known stability fixes. Owner's board (B550I AORUS PRO AX) has a Realtek 2.5GbE chip (RTL8125 family); their connection/upstream is 1 Gb/s, so the link normally runs at 1 Gb/s. That is expected, not a fault. Bass uses the in-kernel r8169 driver by default and offers the vendor r8125 driver only if the in-kernel one shows drops or latency spikes.
- *DNS:* systemd-resolved with a fast resolver (Cloudflare or Quad9) over encrypted DNS-over-TLS, with caching; owner can switch resolver in the Control Center. Faster lookups and harder to snoop.
- *Backups don't hog the line:* scheduled backups are bandwidth-limited and paused while Bass Boost is on.
- *Control Center "Network" page:* link speed/duplex check (shows 1 Gb/s as normal for this setup; warns only if it drops below that, e.g. to 100 Mb/s from a bad cable or port), current DNS, bufferbloat test link.

**Terminal** — Konsole (KDE's terminal) on Ctrl+Alt+T, plus Yakuake, a drop-down terminal that slides from the top of the screen on F12 (handy on the ultrawide, and works over a game). Bass color theme and font in both. Shell: zsh with autosuggestions and syntax highlighting (commands pasted from bash guides still work), a clean prompt showing folder and git branch, and the `bass` command with tab-completion.

**Mod tools** —
- *Grimoire* (Deadlock mod manager: GameBanana browser, profiles, hero locker, crosshair designer) — native Linux app, preinstalled via the Bass repo (from the AUR `grimoire-bin` package). Pointed at Steam's Deadlock install automatically.
- *CurseForge* — the standalone CurseForge app has an official Linux version, preinstalled (AUR `curseforge-bin`), with the helper needed so "Install" links from the website open the app. On Linux the app currently only manages Minecraft: Java Edition and World of Warcraft. Owner uses CurseForge for **Minecraft**, which is supported. Java runtimes needed by modpacks are included.
- *Overwolf* — Windows-only platform; not included. (The Overwolf-based CurseForge app and Overwolf overlays/apps won't run on Bass.)

**Wallpaper Engine** — no native Linux version; Bass uses the community Wallpaper Engine plugin for KDE Plasma 6 (from the AUR; maintained fork chosen by the builder), which plays wallpapers straight from the owner's Steam Workshop subscriptions.
- *Setup:* owner keeps Wallpaper Engine installed in Steam (it runs through Proton only to download Workshop content). The Welcome app has a step that finds the Steam library and links the plugin to it; wallpapers are then picked in KDE's normal wallpaper settings, per monitor (21:9 main + any others).
- *What works:* video and web wallpapers reliably; scene wallpapers mostly, but some can crash the KDE desktop. Wallpaper Engine's editor (making your own) is Windows-only and not supported.
- *Crash recovery:* Control Center "Reset wallpaper" button (and `bass wallpaper reset`) removes the bad wallpaper setting and restarts the desktop, the known fix, so a broken wallpaper never needs manual config editing.
- *Performance:* wallpaper pauses when a game is fullscreen and whenever Bass Boost is on, so it uses no GPU while gaming. Lock screen uses a static Bass wallpaper (plugin doesn't support the lock screen).

**Extra gaming boosts** (all chosen by owner) —
- *XMP/EXPO + PBO check:* Bass reads actual RAM speed; if it's running at default JEDEC speed instead of the kit's rated XMP/EXPO speed, the Control Center and Welcome app flag it with BIOS steps for the owner's Gigabyte B550I AORUS PRO AX (XMP in Tweaker menu, etc.). Same page explains PBO + Curve Optimizer for the 5700X as an optional, owner-applied BIOS tweak (Bass never changes BIOS settings itself; owner tests stability). Also checks Resizable BAR / Above 4G Decoding status.
- *DX11 over DX12 helper:* NVIDIA's biggest Linux loss is DX12 via vkd3d-proton. For games that offer a DX11 mode, the game helper sets the right launch option in one click, and the Control Center can compare the two.
- *DLSS + Reflex by default:* Proton environment set so DLSS and NVIDIA Reflex work in supported games (dxvk-nvapi), with Proton's DLSS auto-updater enabled for the newest DLSS version.
- *amd-pstate:* the active amd-pstate CPU driver for faster boost response on the 5700X; Bass Boost switches its energy preference to performance.
- *Split-lock fix:* split-lock mitigation disabled (as SteamOS does) to stop the severe stutter it causes in some games. (Not a security mitigation; CPU vulnerability mitigations stay on.)
- *Shader compiling at idle:* Steam's background shader processing limited so it runs when the PC is idle, not mid-game.
- *Game profiles:* per-game memory of best Proton version, launch options (DX11, gamescope/ultrawide, MangoHud), applied automatically; editable in the Control Center game helper. Starts from known-good defaults for games the owner plays (e.g. Deadlock).
- *Frame generation for any game:* lsfg-vk (Linux port of Lossless Scaling's frame generation) set up and toggleable per game. Requires the owner to own Lossless Scaling on Steam.
- *Honest limit:* games whose anti-cheat blocks Linux (e.g. Valorant, Fortnite) won't run; no tweak fixes that.

**Hear-better audio** (all chosen by owner) — sound quality is set by the GoXLR Mini's DAC and the headphones; Bass's job is to keep the path clean and add useful processing:
- *Clean signal path:* volumes capped at 100% (no software boost/clipping), PipeWire's high-quality resampler for anything not at the GoXLR's sample rate.
- *Virtual surround (HRTF):* games output 7.1; an HRTF filter renders it binaurally for headphones so positional cues (footsteps) are clearer. Applied to game audio only, toggleable.
- *Headphone correction EQ:* AutoEq profile for the owner's **Sennheiser HD 280 PRO** loaded in EasyEffects, toggleable. Closed-back headphones suit the HRTF virtual surround.
- *Game "focus" preset:* starter EasyEffects chain (compressor + EQ) that lifts quiet cues and tames loud peaks; owner fine-tunes.
- *Per-app routing presets:* games → surround + focus chain; music → untouched (correction EQ only); Discord/Vesktop → voice-clarity preset.
- *How the routing actually works:* the GoXLR's Game/Music/Chat outputs are stereo, and EasyEffects processes one chain per output. So: games output to a Bass virtual 7.1 sink → HRTF + focus chain → GoXLR Game channel; music → correction-only chain → GoXLR Music; Discord → voice chain → GoXLR Chat. Built as PipeWire virtual sinks (filter chains), with EasyEffects for the owner's own tweaks.
- *Mic path:* the GoXLR mixes the mic in hardware for its Broadcast and Chat-mic outputs, so software mic processing (EasyEffects noise suppression etc.) only applies where an app takes the mic from the EasyEffects output. Default: Discord and OBS use the GoXLR hardware-processed mic; EasyEffects mic chain is opt-in per app.

**Fan control** — CoolerControl preinstalled. The B550I AORUS PRO AX's fans/sensors sit on an iTE I/O chip that the stock kernel driver may not fully support; Bass ships the community it87 driver (DKMS) so fan headers are controllable. GPU fan curve via NVIDIA support in CoolerControl. Presets: Quiet (desktop/idle), Balanced (default), Performance (applied automatically by Bass Boost). Shows CPU/GPU temps and fan speeds; temps also available in MangoHud and the Control Center. Safe fallback: if CoolerControl stops, fans return to BIOS control.

**Auto-cleanup (asks first)** — once a month, a notification shows what could be cleaned and how much space it frees: old package downloads (keeping the last 2 versions for rollback), old logs, expired snapshots beyond the keep limit, orphaned packages, leftover shader caches for uninstalled games. Owner reviews and approves or skips; nothing is deleted automatically. Also runnable from the Control Center / `bass clean`.

**Startup the owner's way** — at login: Steam starts minimized to tray, Vesktop starts minimized, GoXLR Utility loads the owner's profile, EasyEffects loads its presets, CoolerControl applies the Balanced curve. List editable in the Control Center (add/remove apps, minimized or not).

**Reliable sleep and wake** — NVIDIA's suspend/resume services enabled with video-memory preservation, so games/desktop don't come back as a black screen or crash; GoXLR and network re-initialize cleanly after wake. Sleep tested as part of release checks. Show Mode still blocks sleep.

**Discord game status** — Vesktop's built-in rich-presence bridge (arRPC) on, so Discord shows what's being played, including Proton/Wine games. Toggle in the Control Center for privacy.

**Bass sound theme** — an original set of system sounds (login/boot, notification, device plugged/unplugged, error, volume change, screenshot) designed to match the boot sound; set as the KDE sound theme. Owner can swap any sound in the Control Center. All sounds are original (no copyrighted samples). Owner may want to make these themselves.

**Webcam settings** — Cameractrls preinstalled: lock exposure, white balance, gain and focus; pick the camera's highest-quality resolution/frame-rate mode. Settings persist across reboots and replugging. (Owner chose this only; the OBS "Bass Cam" virtual-camera preset and phone-as-webcam were not chosen.)

**Nintendo Switch controllers** —
- *Original Switch Pro Controller and Joy-Cons:* in-kernel driver (hid-nintendo), USB and Bluetooth, plus joycond so two Joy-Cons pair as one controller (or each works solo). Steam Input profiles with Nintendo button layout (A/B, X/Y not swapped by surprise); gyro available in games that support it.
- *Switch 2 Pro Controller, Joy-Con 2, NSO GameCube controller:* kernel driver arrived in Linux 7.4 (preliminary). USB works; wireless support is newer/partial, so Bass may add the community Switch 2 Bluetooth packages if needed. Steam also supports the Switch 2 Pro Controller. Included for future use.
- *Owner's controller — PowerA wireless Pro-style controller (original Switch):* connects over Bluetooth using the PC's onboard Wi-Fi/Bluetooth module (the board's SMA antennas must be attached for a solid signal). It presents itself like a Switch Pro Controller, so the in-kernel Nintendo driver is the first choice; third-party Pro-style controllers sometimes trip that driver up because they don't implement every feature the official one does. Fallbacks, in order: kernel quirk/updated driver, the alternative hid-nx driver, then Steam Input handling it directly. No rumble expected (PowerA's Switch controllers generally lack it). This controller is tested first since it's what the owner uses; button layout set so Nintendo A/B/X/Y land correctly.
- Pairing walkthrough in the Control Center's Controllers page; Bluetooth on at boot.

**App menu + taskbar** — modeled on the owner's current Nobara/KDE panel: bottom taskbar on the 21:9 screen with a searchable app launcher (type to find apps/settings, favorites, power options), pinned apps (Steam, Zen, Vesktop, file manager, Control Center, terminal, CurseForge, Grimoire), open windows, system tray (GoXLR, EasyEffects, CoolerControl, network, volume, Bass Boost/Show Mode toggles), clock. Secondary Philips screen gets a slim taskbar showing only its own windows. Bass-themed; owner can rearrange in KDE's panel editor.

**Anti-cheat / ban safety** — honest framing: running Linux/Bass itself isn't cheating; games either support Proton (EAC/BattlEye Linux support enabled by the developer) or block Linux and refuse to start. Bans come from tampering. Rules:
- *Never touch game files or memory.* Game profiles only use Steam launch options and environment variables. No DLL injection, no memory tools, no OS spoofing.
- *Never disguise Linux.* Bass won't fake being Windows to get past a game that blocks Linux; that's the kind of thing that does get accounts banned.
- *Anti-cheat aware game helper:* for games with kernel/active anti-cheat, the helper shows the game's Linux status (AreWeAntiCheatYet data) and, by default, turns **off** extras that hook into the game: lsfg-vk frame generation, DLSS version override, and any non-standard Vulkan layers. Standard, widely used tools stay allowed (MangoHud, gamescope, GameMode, Steam overlay), with a per-game switch to turn them off too.
- *Mods:* Grimoire/Deadlock mods follow the game's normal mod folder; the helper notes the developer's stated policy and warns on games where mods are risky in online/ranked play. Minecraft mods via CurseForge: server rules apply.
- *Limit:* Bass can't guarantee a game developer's anti-cheat decisions; it only guarantees Bass itself never does anything that looks like cheating.

**Boot crash report** — owner's workflow: Bass fails to boot → owner photographs the screen → Claude reads it and fixes it. So the screen must be readable in one phone photo.
- *When:* (1) boot drops to emergency/rescue mode (a failed service, missing drive, bad config); (2) the desktop/login screen fails to start; (3) the kernel panics; (4) the previous boot failed (detected via boot counting) even if this one succeeded.
- *What it shows ("Bass Boot Report"):* large, high-contrast text, one screen: Bass version and build date, kernel and NVIDIA driver versions, last update date and which packages changed, the failed step(s)/service(s), the ~15 most relevant error lines (filtered, not the whole log), disk/mount status, and a short report code. Plus a QR code containing a compressed copy of the fuller log for extra detail if the photo is clear enough.
- *What it offers:* 1 = reboot into the last working snapshot (the undo button), 2 = retry, 3 = open a terminal, 4 = show more log pages (for further photos).
- *Kernel panics:* show a QR/panic screen where the graphics driver supports it; otherwise the report is shown on the next boot from the saved log.
- *Afterwards:* every report is saved to a file; on the next successful boot the Control Center shows "Bass had a boot problem" with the report and a `bass report` command that reprints it.
- *Never* includes passwords, Wi-Fi keys or personal files in reports.

**Release plan (phased)** — 33 features is a lot for one person to maintain, and shipping them all at once makes breakage hard to trace. Proposed:
- *Bass 1.0 (must work on day one):* base + kernel + NVIDIA, KDE + taskbar, Steam/Proton/Wine, Bass Boost, undo button, boot crash report, security set, GoXLR + mic, Control Center (basic), Welcome app, backups, ethernet basics, ultrawide basics, controller, Zen, Discord, terminal, Show Mode + MA3 (if the test passes).
- *Bass 1.1+:* the rest (Wallpaper Engine, audio extras, game profiles, frame gen, sound theme, cleanup, webcam, fan presets, etc.), added a few at a time.
- *Release checks before each version:* boots, sleeps/wakes, rollback works, Secure Boot boots, GoXLR + controller + both monitors work, a DX11 and DX12 game run, MA3 launches.

**Default apps** — Steam, Vesktop, Zen Browser, Wine (staging), Winetricks, Proton-GE, ProtonUp-Qt, MangoHud, GameMode, a file manager, terminal, and an AUR helper (paru or yay) so non-native Linux apps are one command away.

## Resolved in review (owner, 2026-12-12)

- **MA3:** owner skips the Wine test. MA3 support is best-effort: Bass ships the MA3 Wine setup and installer helper, and if 2.4.2.2 won't run, a fallback (small Windows partition, or another machine) is decided then. Nothing is lost versus today, since MA3 didn't run on Nobara either.
- **Games:** owner will re-download; no Steam library preservation needed.
- **Backups:** external drive arrives Monday. Until then Welcome app's backup step can be skipped, with a Control Center reminder until a destination is set. Owner confirms there are no important files on the PC, so no pre-install backup is needed; install can happen anytime.
- **Discord:** Vesktop. Nitro is tied to the account, so Nitro perks (higher-quality streaming, uploads, emoji) work in Vesktop too; no reason to switch. Installed native (not sandboxed) so game status works. *(Claude's call: native, since game status was chosen.)*
- **Browser:** Zen only, no Brave import.
- **Phased release:** approved (Bass 1.0 core first).
- **Rescue USB:** approved; the Bass install USB doubles as the rescue stick.
- **Sober (Roblox):** not preinstalled.

## Left to the builder

- Exact snapshot tooling (snapper + snap-pac + boot-menu integration; bootloader choice to match).
- Whether the Bass repo is hosted on GitHub Releases or elsewhere.
- Exact Bass Boost service list and NVIDIA settings mechanism.
- Theme details beyond "Bass-branded."
- Packaging of Zen Browser (AUR binary vs Flatpak).

## Owner decisions recorded

- Approach 1 (Bass ISO on CachyOS optimized repos).
- Features: Bass Boost, Undo button, Faster Windows games, MangoHud + ProtonUp-Qt, Vesktop, Show Mode.
- grandMA3 is for programming only, version 2.4.2.2.
- Add GoXLR Mini support and custom microphone options.
- Add security better than Windows without hurting performance.
- No VST/yabridge support: GoXLR DSP + EasyEffects is enough.
- Extras chosen: less stutter, OBS, Bass Control Center, Welcome app, real backups, boot sound. (Not chosen: instant replay, Sunshine, REAPER/Ardour, QLC+, music-reactive RGB.)
- Bass replaces Nobara.
- Desktop: "whichever is best for performance" → KDE Plasma (Claude's call, reason above).
- Also chosen: ultrawide support, better Ethernet, terminal, Grimoire + CurseForge (Minecraft), Wallpaper Engine, all extra gaming boosts, all hear-better audio items, fan control, auto-cleanup (asks first), startup apps, reliable sleep, Discord game status, sound theme, Cameractrls, Switch controller support, taskbar like current setup, ban safety, boot crash report.
- Hardware confirmed: 5700X, 32 GB, RTX 4070, B550I AORUS PRO AX, MAG301CR2 + Philips 221V8LB, GoXLR Mini, HD 280 PRO, PowerA wireless Switch controller.

## Calls Claude made (check these)

- KDE Plasma over Hyprland.
- Vesktop as the Discord client.
- CachyOS gaming kernel with BORE scheduler + NTSYNC.
- Btrfs + automatic snapshots in the boot menu as the "undo button."
- Calamares as the installer.
- Vesktop native (not sandboxed) so game status works.
- GoXLR's hardware DSP as the main mic chain, EasyEffects as an optional software layer.
- Default app-to-GoXLR-channel routing.
- Terminal: Konsole + Yakuake (F12 drop-down), zsh.
- Audio extras all included; HD 280 PRO correction profile.
- Boot crash report: one-screen, photo-friendly, with QR log, rollback option, saved for next boot.
- Anti-cheat safety: injecting extras auto-off in anti-cheat games; never modify game files or spoof the OS.
- Gaming extras all included; BIOS changes are guided, never automatic.
- Wallpaper Engine via KDE plugin; paused in games/Bass Boost; one-click reset for crashing scene wallpapers.
- No Overwolf (Windows-only); standalone CurseForge instead.
- Ethernet: BBR + fq/CAKE, EEE off, encrypted DNS default, per-chip tuning, backups throttled during Bass Boost.
- Ultrawide: gamescope + launch-option helper for games without 21:9 support; 21:9 artwork; KDE tiling presets.
- Boot sound plays once at desktop load, not on every login/unlock.
- Backups weekly, game installs excluded, warning after two weeks without a backup.
- Control Center and `bass` command share the same scripts.
- Prebuilt NVIDIA modules instead of DKMS; reuse CachyOS settings instead of duplicating.
- Secure Boot keeps Microsoft keys (GPU firmware).
- Phased release plan.
- Security set: firewall, own-key Secure Boot, AppArmor, Flatpak Zen/Vesktop, mitigations on, vetted AUR, encryption optional (off by default).
