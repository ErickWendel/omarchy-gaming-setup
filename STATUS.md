# Current implementation and verification status

Last updated: 2026-12-21 (games disk shared with the laptop over NFS).

This is the resume point for the next work session. Do not rerun the initial
investigation or close the unresolved GitHub issues solely because their files
and services are installed.

## User-verified results

| Component | Result | Current status |
| --- | --- | --- |
| OpenRGB (#3) | Fixed for 1.1, awaiting reboot check | OpenRGB 1.1 (2026-10-20 update) moved profiles to `profiles/<name>.json` and renamed `static-green.orp` to `.bak`, so the service's `.orp` path failed ("Profile not found"). The service now runs `--profile static-green` and setup installs the JSON profile; the live service logged "Profile loaded successfully". 1.1 also asks once for the ARGB header sizes (30, 4, 4), which it stores in `Configuration.json`. |
| Delta Center (#4) | Fixed, awaiting user check | Root cause found: the renamed autostart entry still launched a visible instance. A reboot/login check is still needed. |
| Steam Big Picture (#5) | Scope changed | Returning to Big Picture after a game is abandoned (see below). PS opens Big Picture from the desktop and Steam's own menu in Steam games; awaiting a final user run with helper `b2fbc22`. |
| G29 wheel in PS4 mode (#9) | Accepted by user, issue closed | Native `c24f` mode with force feedback; udev switch installed and `check` passes after reboot. A wheel power-cycle and in-game force feedback were not separately reported. |
| G923 wheel (Xbox edition) | Working, verified by user 2026-10-23 | `usb_modeswitch` switches `c26d` to `c26e` on plug; `components/g923/g923.sh check` passes and Oversteer sees it. NFSU2 drives correctly through the wheel wrapper with `pedals_to = -Z`; since 2026-10-24 the wrapper gives NFSU2 a copy of the wheel without the clutch, which spun the camera (component README). Since 2026-10-23 it runs on `logitech-trueforce-dkms` with `g923_xbox_dd_engine=1`; the user found force feedback clearly better than on `hid-logitech-hidpp` in NFSU2, Assetto Corsa and Forza Horizon 5. Forza Horizon 5 and Assetto Corsa still need their controls redone for it. Rev lights follow RPM in Assetto Corsa (`logi-launch`) and, since 2026-10-24, in Forza Horizon 5 (Data Out bridge, `components/forza-horizon-5`). |
| USB handbrake | Bridge installed, accepted by user | `omarchy-handbrake-bridge` exposes an "Omarchy USB Handbrake" plain joystick (SDL-verified). Rerun `handbrake.sh install` (or replug) if `check` reports raw nodes still visible. FH5 still has the unused `PROTON_ENABLE_HIDRAW` launch option; remove it with Steam closed. |
| Assetto Corsa | Fixed, races verified by user | CSP now patches the game on a Proton 9.0 prefix (created with GE-Proton9-20). A full race ran without crashing. Ticking ReShade effects in-game still crashes CSP; edit the preset outside the game. `components/assetto-corsa/assetto-corsa.sh check` passes. |
| NFS Underground 2 PC (Pinnacle of View) | Working, verified 2026-10-20 | ReShade runs as a Vulkan layer over Pinnacle's DXVK (Khronos `vulkan-1.dll`, patched DXVK); every effect compiles. DLSS does not run: the game cannot import the DLSS host's shared textures, so no frame reaches it. Under GE-Proton 11 DLSS 5 ran (with DLSSNR in `host64/`), but the wheel broke; rolled back on 2026-10-22, steps in the component README. `components/nfsu2/nfsu2.sh check` passes. Texmod and dgVoodoo2 were dropped (see the component README). |
| NFS Most Wanted Remaster (DODI repack) | Working, G923 verified by user 2026-10-24 | Boots to the attract race at 3440x1440 with the repack's mods (Extra Options, Widescreen Fix, Unlimiter cars, Xbox 360 rain). The repack's ReShade compiled only some effects with Wine's compiler; with Microsoft's `d3dcompiler_47` every effect compiles (user-verified). Steam shortcut `3000485560` on UMU-Proton-10.0-4. G923 Xbox edition: steering, pedals, paddles and force feedback work in races through `nfsmw-wheel-wrapper`, which gives the game a virtual wheel with combined pedals. Pinnacle of View installed 2026-10-24 (`nfsmw.sh pinnacle`, `pinnacle-revert` restores the repack's ReShade): every effect compiles, with the NFSU2 bloom settings (the pack's streaks washed the picture out; user-verified); DLSS does not run on UMU-Proton 10, as in NFSU2. Not yet tried: the G29, the TexMod texture packs. `components/nfsmw/nfsmw.sh check` passes. |
| F1 2020 | Set up 2026-10-24, awaiting user check | ReShade 6.8.0 with the Ryan McKane preset: every effect compiles; its colour grading was retuned (less dark and blue). G923: the missing `Rz` read as a held brake (game telemetry: brake=1.00 at full throttle), so the automatic gearbox stuck in reverse. The action map now defaults Brake to `Z`, but the profile save keeps its own copy: Brake must be rebound in game by pressing the pedal; not yet confirmed. Rev lights follow RPM with synthetic telemetry through `omarchy-f1-2020-rev-lights`; not yet seen in a race. A Hyprland rule (`components/hypr`) opens the game fullscreen on DP-1: tiled, it resized itself to the tile and lost 3440x1440 between launches. `components/f1-2020/f1-2020.sh check` passes. |
| PCSX2 with DLSS 5 | Working, verified 2026-10-21 | Windows PCSX2 2.8.1 under GE-Proton11-1 with ReShade 6.8 and DLSSNR Linux v0.10.0: `CreateFeature(18) ... Success`, about 59 fps at 58% GPU in Burnout 3 (Model C, one pass, 3x). `components/pcsx2-dlss5/pcsx2-dlss5.sh check` passes. Open: Steam shortcuts still start the Linux PCSX2, so the PS button opens Big Picture over a directly launched game; the game window must be sized per game (`depth-sizes.conf`, 640x448 by default). Next: start it from Steam and detect each game's depth size automatically. |
| Burnout 3 (PCSX2) wheel + ultrawide | Set up 2026-11-07, wheel verified by user | G923 as a Driving Force Pro on USB port 1 (steering, pedals, buttons, force feedback on SDL-0); user confirmed it drives. `omarchy-pcsx2` sets the wheel to 360° while PCSX2 runs and restores it after. Force feedback is already at the driver maximum (gain, strength, game gain 100); PCSX2 has no FFB gain of its own. 3440x1440 patch (`components/pcsx2/patches`, rescaled from Aero_'s 16:9 fix) enabled for SLUS-21050; not yet seen in game. The guest takes the owner's PCSX2 settings at each launch. The launcher no longer fails after the guest has run PCSX2 (shared `/tmp` extraction folder). |
| Bomba Patch (PCSX2) on the laptop | Fixed 2026-12-27, frame rate not yet checked by user | Under 20 fps: on the laptop Vulkan lists the Radeon 610M first and PCSX2 (no adapter set) rendered 6x upscale on it. `omarchy-pcsx2` now sets `MESA_VK_DEVICE_SELECT` to the NVIDIA GPU's PCI ID; a test launch logged `using first (NVIDIA GeForce RTX 5080 Laptop GPU)`. The laptop was also on battery with the `power-saver` profile during the test. |
| YARG (YARC launcher) | Songs working 2026-11-13; guest run pending | 1,391 songs (Ultimate REpack) in `/wdblack_4TB/Games/YARC/Songs`; YARG scanned them. `~/.local/bin/omarchy-yarg` shares settings, profiles and the song folder with the guest (`tests/yarg-test.sh`). Native "YARG" Steam shortcut (3495625513) with SteamGridDB artwork and icon is in place. Not yet run from the guest login. 2026-11-15: launcher runs YARG on native Wayland + OpenGL on the largest monitor (fixes menu clicks that only worked after switching monitors); CRKD guitar bindings are manual. 2026-11-20: Steam shortcut now runs YARG Nightly b4164 (career mode; settings in `.../YARG/nightly`, copied from Stable on first start) with `-download-location` so the 5 band-stage venues and the official setlist load. Song videos play via VP8 `bg.webm` (`omarchy-yarg-videos`, BackstageHero offsets negated for YARG); VLC 4 shows black on NVIDIA, parked. 34,438 duplicate charts moved to `CloneHero-Duplicates`. 2026-11-20 (later): `omarchy-yarg` now runs the Windows build (b4164) under GE-Proton11-1 on Wine Wayland: H.264 MP4 videos play without conversion, the CRKD guitar is detected and bound automatically; BackstageHero only fixes offsets now; the 27 VP8 copies (3.2 GB) were deleted and 280 Windows-invalid song names renamed (`omarchy-yarg-windows-names`). Audio latency and the guest run not yet checked. 2026-11-21: PS3 Guitar Hero drums (12ba:0120) work in the Linux build after a hidraw udev rule (`components/yarg/install-instruments.sh`); the Windows build can't read PS3 instruments under Wine (no GameInput), so `omarchy-yarg` defaults to the Linux build again. Song videos need VP8 `bg.webm` copies again (conversion planned for 2026-11-22 overnight); CRKD bindings manual on Linux. |
| BackstageHero | Installed 2026-11-20; no song folder processed yet | `components/backstagehero`: AARP41298 fork (`main-con-suppot`, pinned `cc48438`) from source with a uv venv; `omarchy-backstagehero` + app menu entry. Opens and lists folders; CON packs need Nautilus (Windows), not set up. |
| Session restore | Installed 2026-12-17, awaiting reboot check | `components/last-session`: omarchy-last-session plugin v0.4.7 pinned at `b4f1b0a`, enabled, and saving snapshots; `last-session.sh check` passes. Not yet seen across a reboot, and not tested with a game window open at reboot (it may relaunch the game). |
| Games disk sharing (laptop) | Working 2026-12-22 (NFSv3 + prewarm); wheel and guitars on the laptop pending | 2026-12-22: the laptop plays over NFSv3 instead of 4.2, because Wine's per-file xattr reads were 190k round trips a session (FH5: about 9 min to its menu, on a black screen). `omarchy-nas-prewarm.service` caches each game's file metadata as it starts, and attributes are kept for an hour, so FH5 opens 3,000 files in 0.03 s with no NFS requests (27 s before). Cyberpunk is ready about 40 s after a launch following a boot, with 3 s of that spent on the share; FH5 reaches its title screen in about 50 s after a boot and 45 s when cached (9 min on 4.2). Cyberpunk after a boot reaches "press to continue" at ~40 s from the share, the same as from the laptop's SSD. YARG's ~75k-song rescan takes ~55 s after a boot and ~9 s cached (7.9 min before the song prewarm). A v4.1 lease mount keeps the sleep guard working. `omarchy-nas-bench` measures launches (see components/nas/README.md). `components/nas` with `config/machine.json` roles: the desktop exports SteamLibrary, Games and Emulation over NFS to the laptop's mDNS addresses (cable and Wi-Fi), blocks sleep while mounted and runs Netdata; the laptop automounts them at the same `/wdblack_4TB` paths with a 400 GB FS-Cache, Netdata streaming and the "Games share" bar widget (game being loaded, MB read, load time; log in `~/.local/state/omarchy-nas/loads.log`). Launch speed: Steam runtimes and each game's Proton prefix run from the laptop's SSD (prefixes sync to the desktop every minute, paused while a game runs), attribute caching, and the `statfs-cache` preload cut MK1 from no window after 4 min to a window in 35 s; the benchmark holds 60 FPS on Ultra. Open: MK1's slow-storage warning (online play) came back 2026-12-22 at 20 MB/s, from small-read round trips; retest with the laptop on a cable and the cache filled. Verified on the laptop: NFSU2 with ReShade and Extra Options, MK1, Cyberpunk over Wi-Fi only (cold: window 137 s; warm from FS-Cache: title screen about 41 s; `omarchy-nas-warm` fills the cache ahead). Wi-Fi to Wi-Fi topped out at 34–55 MB/s; with the laptop's MediaTek card freed to link at 160 MHz (`disable_clc=1`, written by `install`) it reaches about 70 MB/s (580 Mbit/s raw TCP), which NFS already reaches. The laptop pulls the desktop's Steam setup (new games, Proton choices, launch options, shortcuts) every 5 minutes through the share (`omarchy-nas-steam`); the export ran on the desktop 2026-12-22, the laptop side is not yet installed there. NFSMW works on the laptop: Pinnacle's DLSS host window must equal the game window (2048x1280 there, 3416x1386 on the desktop), so `nfsmw.dlss_host_size` in config/machine.json is set by the wheel wrapper before each launch. `nas.sh check` passes on both machines. |
| Emulator saves on both PCs | Installed on both 2026-12-22; a full play session on each PC pending | `components/emulators/saves.py` keeps RetroArch, Ryujinx, DuckStation, shadPS4 and Azahar saves in `/wdblack_4TB/Emulation/saves` (EmuDeck's links still named the Steam Deck). The laptop mounts `Emulation/saves` and `Emulation/storage` separately with a 3 s attribute cache, so PCSX2 and RPCS3 saves are fresh too. On the laptop, RetroArch and Mario Kart 8 (Ryujinx) wrote their saves to the games disk; not run on the desktop yet (its GPU was busy). |
| Emulator app entries (#6) | Working, verified by user 2026-10-24 | Ten validated `omarchy-gaming-*.desktop` entries replaced EmuDeck's tab-indented ones (backups under `~/.local/state/omarchy-gaming-setup/backups/.local/share/applications/`). `emulators.sh check` passes. The emulators show up in Omarchy's launcher search (user-verified). Steam shortcuts for them are not wanted: they are started from Omarchy's launcher (decided 2026-10-24). |
| GExtended storage (#2) | Checked in place, clean 2026-10-24 | `scripts/storage.sh fsck` ran a full read-only `e2fsck -fn`: clean (91,981 files, 77M of 244M blocks), no ext4 errors recorded, back read-write at `/run/media/erickwendel/GExtended` with the same UUID. No copy or reformat was needed. The drive (BOT only, no UAS) reads about 91 MB/s at 5 Gb/s through a USB 3.2 hub; moving it to a port on the PC is the remaining step against the earlier read-only flips. |
| PCSX2 controllers (#7) | Partial pass | Controllers work with Steam Input disabled; Share + Options opens PCSX2's pause menu (user-verified). PS → PCSX2 pause menu via `Escape` is installed and awaiting a user run. `check.sh` now reports udev rules, controller read access and Steam Input per shortcut; `OMARCHY_PCSX2_DIAGNOSE=1` logs each launch for a Steam/direct comparison. |
| Keyboard wake from suspend | Working, verified 2026-12-18 | `components/keyboard-wake`: before each suspend the `omarchy-keyboard-wake` sleep hook lets USB keyboards and the hubs above them wake the machine. Suspended 88 s with nothing waking it, then the TRACER USB keyboard woke it (`wake event 0x0`). The roBa Bluetooth keyboard is not used: with the radio allowed to wake the machine, roBa's reconnect attempts woke it by itself after 32–34 s; roBa and the MX Master 3S are left at `WakeAllowed: no`. Monitors: DDC power off/standby does not work on these two (component README); they go to no-signal standby. `keyboard-wake.sh check` passes. |
| Battery life (laptop) | Updated 2026-12-31; NVIDIA power-off needs a new login | `components/battery-saver`. 2026-12-30: idle on battery in `power-saver` the laptop drew 43 W, estimating 52 min. On battery it now runs the panel at 60 Hz (kept across reloads by `battery-saver.lua`), caps brightness at 50% and switches the MSI EC profile to Battery (Performance had stayed on after a reboot): 43 W to 29 W, 2.8 h estimated from full. The NVIDIA GPU stayed `active` after a login with `AQ_DRM_DEVICES` set: Hyprland still loaded `libEGL_nvidia` and held `/dev/nvidia0`. The env file now also limits Hyprland to Mesa's EGL, and the msi-control widget stops calling `nvidia-smi` while the GPU sleeps. To verify: log out and back in, then check the GPU's `runtime_status` is `suspended`. Battery: it reported 56.9 of 87.4 Wh (65%) after weeks at the 80% limit; one charge to 100% brought it back to 84.5 Wh (97%), so the earlier number was a stale estimate. |
| Hibernate on lid close (battery) | Installed 2026-12-18, awaiting user test | `components/lid-hibernate`: in a bag the laptop woke from suspend by itself within a minute (non-Bluetooth wake, cause not found) and stayed on. Hibernation set up with `omarchy-hibernation-setup` (30.5 GB `/swap/swapfile`, `resume=` active after reboot), `nvidia-hibernate`/`nvidia-resume` enabled, `HandleLidSwitch=hibernate` installed; `lid-hibernate.sh check` passes. Not yet tested: close the lid on battery with no USB-C power, check it powers off and the session comes back after the disk password. The disk password screen has no Bluetooth: type it on a wired or the built-in keyboard. |
| Elgato Prompter as a monitor | Working, verified 2026-12-21 | `components/prompter`: AUR `evdi-dkms` 1.15.1 (DKMS, both kernels) and `displaylink` 6.4; with `displaylink.service` running the Prompter is `DVI-I-1` 1024x600@60 in Hyprland, right of the BenQ. Elgato Studio (WinUI 3 MSIX) cannot run under Wine; QPrompt (Flatpak, user) runs fullscreen on it. The AUR `qprompt` 2.0.3 build does not start against Qt 6.12 (missing Material imports). The `erickwendel.prompter` bar widget toggles the screen: a disabled output turned the Prompter fully dark. `prompter.sh check` passes. |
| LG air conditioner widget | Working, verified 2026-12-22 | `components/thinq-ac`: `omarchy-thinq` + `erickwendel.thinq-ac` bar widget over LG's ThinQ Connect API (PAT, BR → api-aic). On the real AC (RAC_056905_WW) status, target temperature (20 → 20.5 → 20), energy saving and swing changes were all confirmed by the AC. Jet mode is not in the public API for this model (fan `POWER` refused with 2201, `longPowerWind` with 2207); it works through LG's private API after `omarchy-thinq private-login` (Jet on/off verified 2026-12-22). |

## Installed state

- OpenRGB's internal `AutoStart.enabled` is `false`, its legacy active XDG
  autostart entry is absent, and `openrgb.service` is enabled for the graphical
  session. The reboot test passed.
- `scripts/delta.sh` manages Delta Center: `delta-center.service` runs
  `delta-center-launch --hidden` for the graphical session and no file in
  `~/.config/autostart` launches Delta. The application-menu entry is kept and
  shows the window of the running service instance (no second instance).
- Helper `b2fbc22` is installed: PS opens Big Picture only when no game runs,
  is left to Steam Input during Steam games, and sends `Escape` to PCSX2. It
  no longer polls processes/windows or touches Steam's windows.
- All nine detected PCSX2 Steam shortcuts call `~/.local/bin/omarchy-pcsx2`
  and have Steam Input disabled. The launcher forces `QT_QPA_PLATFORM=xcb`.
- `PCSX2.ini` uses the Vulkan renderer and the managed hotkeys from
  `components/pcsx2/configure_pcsx2_ini.py`.
- Steam and Sunshine do not start at login on the desktop since 2026-12-23
  (`login` in `config/machine.json`, `components/login-apps`), and the
  Prompter's screen starts off (`components/prompter/prompter.lua`). Checked
  with config reloads; a reboot check is still needed.
- Pre-activation copies of the replaced Delta and Steam helper files are under
  `~/.local/state/omarchy-gaming-setup/backups/manual-activation-20261011/`.

## Delta Center — root cause and fix (2026-10-12)

`systemd-xdg-autostart-generator` reads every file in `~/.config/autostart`,
regardless of suffix. Renaming the legacy entry to
`delta-center.desktop.disabled-by-omarchy-gaming-setup` therefore still
produced `app-delta\x2dcenter.desktop.disabled…@autostart.service`, which
started a visible Delta Center at login (no `--hidden`) three seconds before
`delta-center.service`. The hidden service instance then hit Electron's
single-instance lock, handed off to the visible one, and exited with status 0
("main closed"). OpenRGB's renamed entry had the same problem and was
running a second, unmanaged `openrgb` process.

The `--hidden` argument itself works: with only the service running, Delta
connects to the LCD, enters live mode, and maps no window.

`scripts/lib/common.sh` now moves retired autostart entries, including copies
renamed by earlier releases, into the backup directory. `./setup.sh` installs
both OpenRGB and Delta through it; `./setup.sh --check` passes all OpenRGB and
Delta checks on this machine, and a second run created no new backups.

## Steam and PCSX2 on Hyprland — findings (2026-10-12)

- **Big Picture return is not fixable from outside Steam.** Steam's UI mode
  (`SSGL: UI mode (4->7)` in `gameprocess_log.txt`) is internal. Every helper
  attempt to restore it — re-sending the URI, refocusing/fullscreening the
  window, a return state machine — raced Steam and caused worse failures:
  games opening behind a fullscreen (black) Big Picture window and controller
  input routed to a hidden window. All of that was removed; Big Picture may
  drop to desktop after a game and PS reopens it.
- **The helper must not act on PS during Steam games.** It reads the same
  evdev events as Steam Input; acting on them as well (URI, `Shift+Tab`)
  conflicted with Steam's own Guide handling.
- **Steam only sees X11 windows.** PCSX2 defaulted to native Wayland, so Steam
  kept routing controller input to Big Picture behind the game. The launcher
  now forces XWayland (`QT_QPA_PLATFORM=xcb`).
- **Steam's overlay cannot drive PCSX2.** With Vulkan the overlay draws, but
  it drew misplaced and never received controller input: Steam's hooks rely
  on Xlib while Qt uses xcb. A Hyprland `focus_on_activate = false` rule for
  Steam and `GDK_SCALE=1` were tried and did not help, so neither was kept.
  PCSX2 therefore keeps Steam Input disabled and uses its own pause menu.
- **SDL slot order varies.** A connected G29 wheel becomes `SDL-0`, making the
  PS5 pad `SDL-1`. The pause-menu hotkey is bound on `SDL-0`..`SDL-3`; the
  other PCSX2 hotkeys and player 1 still follow `SDL-0`.
- **Forza's black screen was a resolution mismatch.** Forza Horizon 5 was set
  to exclusive fullscreen at 2560x1440 on the 3440x1440 monitor. Proton fakes
  the mode change with an extra, empty fullscreen window that covered the game
  (the real window floated underneath). Setting `ResolutionWidth` to 3440 in
  the game's `UserConfigSelections` (or Options > Video > Resolution in game)
  fixed it: the game now holds a stable 3440x1440 fullscreen window. Hyprland
  rules for the two windows were tried and are not needed. Other Proton games
  showing a black screen should be checked for the same non-native fullscreen
  resolution first.
- **Forza window rules are managed.** `components/hypr/gaming.lua` (installed
  as `~/.config/hypr/gaming.lua` and loaded by one `require("hypr.gaming")`
  line in `hyprland.lua`) keeps Forza's empty intro window floating at 1x1
  without focus or fullscreen, and opens the titled game window fullscreen.
  User-verified: intros and menu stay fullscreen. Leaving fullscreen is not
  supported while Forza runs in its own fullscreen mode (accepted).
- **Fullscreen goes back to the previous window.** Hyprland allows one
  fullscreen window per workspace; a window opened over a fullscreen one (a
  race from Content Manager, a game from Steam) takes it and does not hand it
  back. `misc.exit_window_retains_fullscreen` gives it to the next window in
  focus history instead (often the wrong one), so it stays off. The
  `fullscreen-restore` user service (`components/hypr`, installed with
  `gaming.lua`) remembers the order windows went fullscreen per workspace and,
  when a fullscreen window closes, focuses the previous one and makes it
  fullscreen again. A launcher that recreates its window (Content Manager) is
  matched by class and title for 4 s. Leaving fullscreen with Super+F opts a
  window out. User-verified with Content Manager and Steam Big Picture.
- **Content Manager hiding to the tray is not a close.** It sometimes hides
  while still fullscreen, before the race window exists. The service took that
  as a close and made Big Picture fullscreen, so the race opened behind it on
  a black screen. A closed window whose process still runs is now treated as
  hidden: only that window coming back gets fullscreen. Other windows get it
  only after the process exits (up to 10 s).
- **Resolution follows the display.** `components/steam/match-resolution`
  (installed as `~/.local/bin/omarchy-match-resolution`) is set as Forza's
  Steam launch option. Before each launch it writes the focused Hyprland
  monitor's resolution (3440x1440 ultrawide or 3840x2160 TV) into the game's
  settings; games are mapped by `SteamAppId` in its `GAMES` table. Verified:
  a deliberately wrong 2560 width was corrected to 3440 at launch. That test
  launch exited after 24 s for an unconfirmed reason; recheck Forza.

## Remaining user verification

- Open Omarchy's app launcher, search for each emulator (Azahar, DuckStation,
  PCSX2, RPCS3, shadPS4, Vita3K, Ryujinx, Xenia, Model 2 Emulator, Steam ROM
  Manager) and launch it.
- Reboot and log in: Delta Center must restore the LCD without opening its
  window, and `./setup.sh --check` must report one hidden instance.
- In a Steam-launched PS2 game, press PS and confirm PCSX2's pause menu opens
  and is navigable; Share + Options must do the same.
- In a Steam game (Forza), press PS and confirm Steam's menu opens over the
  game and the controller works after closing it.
- On the desktop with no game, press PS and confirm Big Picture opens.
- Launch PCSX2 directly through `~/.local/bin/omarchy-pcsx2` and verify both
  controllers still work.

## G29 wheel — PS4 mode (2026-10-12)

The stuck PS4 switch exposes the wheel as `046d:c260`, a DualShock-4 style
HID device that only `hid-generic` binds (no force feedback). Sending the
Logitech "switch mode with detach" command with report ID `0x30` (the same
path `new-lg4ff` uses for the G923 PlayStation edition) re-enumerates it as
native `c24f`, which the installed `new-lg4ff` 0.5.0 binds with 900° range and
full force feedback. Verified live once by hand; the udev rule and helper in
`components/g29/` automate it. Installed and `check` passes after reboot. The wheel has external power, so a
reboot kept it in native mode and did not exercise the udev switch; a
power-cycle/replug test and the Forza checks in `TESTING.md` are pending.
Details and evidence: `components/g29/README.md`.

## USB handbrake (2026-10-12)

The handbrake reports `046d:c219` (Logitech F710/RumblePad 2). `hid-logitech`
claims it, fails rumble setup (`missing HID_OUTPUT_REPORT 0`), and leaves it
unbound, so it has no input node at all. `components/handbrake/` adds
`usbhid.quirks=0x046d:0xc219:0x400000` through a Limine drop-in so
`hid-generic` binds it (verified after the 17:24 reboot; evtest: `ABS_RUDDER`
0→~240). FH5 still did not see it: SDL maps the ID as a RumblePad 2 gamepad and
drops the lever, and `PROTON_ENABLE_HIDRAW` did not help. The global fix is the
`omarchy-handbrake-bridge` service, which hides the raw device and exposes a
plain "Omarchy USB Handbrake" joystick (see `components/handbrake/README.md`).

## Repository publication

The Steam helper is pinned to `ErickWendel/ps5-steam-big-picture@b2fbc22`
through `STEAM_HELPER_REF` in `config/machine.example.env`;
`components/steam/helper.sh` (run by `./setup.sh`) clones the public helper
when no checkout exists and installs exactly that commit. The Delta
repository's local commits, including the migration-helper fix `9fcafe5`,
were pushed on 2026-10-17; this repository does not call that helper.
