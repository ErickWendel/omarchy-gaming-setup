# Omarchy gaming setup

Restores this Omarchy gaming workstation (OpenRGB lighting, the Delta LCD
cooler, the Logitech G29 wheel and USB handbrake, Steam, PCSX2, Assetto
Corsa and NFS Underground 2) from a fresh Omarchy install with one command. The latest
real-machine results are in [`STATUS.md`](STATUS.md); read it first when
resuming work.

This is a personal setup for one machine: its hardware, its games disk
(`/wdblack_4TB`: `SteamLibrary`, `Games` and `Emulation`) and its file
locations. To use it on another machine, copy
`config/machine.example.env` to `config/machine.env`, set your own values,
and run `./setup.sh --dry-run` first.

Related repositories, installed by this one:

- [ps5-steam-big-picture](https://github.com/ErickWendel/ps5-steam-big-picture):
  cloned automatically at the commit pinned in `config/machine.example.env`.
- [delta-cw360lcd-linux-driver](https://github.com/ErickWendel/delta-cw360lcd-linux-driver):
  builds the private Delta runtime archive (see below).

ROMs, BIOS files, proprietary Delta binaries, Content Manager, Steam
userdata, credentials and logs are never committed. `tests/privacy-test.sh`
checks the ignore rules, the working tree and the Git history.

## What this adds to Omarchy

A fresh Omarchy install did not support this hardware, or these games, out of
the box. Each row is something that was missing or broken on stock Omarchy
and what this repository installs to fix it. Details and evidence are in each
component's README and in [`STATUS.md`](STATUS.md).

### Drivers and kernel

| Problem on stock Omarchy | What this repository adds |
| --- | --- |
| **Logitech G29 stuck in PS4 mode** shows up as `046d:c260`, a generic gamepad: 8-bit steering, no force feedback, no wheel range. | A udev rule and helper that switch it to native mode (`046d:c24f`) on every boot and replug, plus the optional AUR `new-lg4ff-dkms-git` driver and Oversteer for range and gain ([`components/g29`](components/g29/README.md)). |
| **Logitech G923 Xbox edition** powers up in Xbox mode (`046d:c26d`), a vendor-class device Linux cannot use; usb_modeswitch has no entry for it. | `logitech-trueforce-dkms` (AUR) switches it to PC mode (`046d:c26e`) on every boot and replug, and its own force engine gives force feedback with the G29's full effect set ([`components/g923`](components/g923/README.md)). |
| **USB handbrake** (`046d:c219`, a Logitech ID) fails to bind: `hid-logitech` expects a rumble report it does not have, so no input device exists at all. | The kernel option `usbhid.quirks=0x046d:0xc219:0x400000` through a Limine drop-in, so `hid-generic` binds it ([`components/handbrake`](components/handbrake/README.md)). |
| **Handbrake lever invisible to games**: SDL maps the ID as a RumblePad 2 gamepad and drops the lever axis, so Steam and Proton never see it. | `omarchy-handbrake-bridge`, a service that hides the raw device and exposes a plain "Omarchy USB Handbrake" joystick. |
| **Delta CW360LCD cooler screen** has only a Windows app. | The Linux build of Delta Center from [delta-cw360lcd-linux-driver](https://github.com/ErickWendel/delta-cw360lcd-linux-driver), a USB access udev rule, and a hidden login service (`scripts/delta.sh`). |
| **Elgato Prompter is not a screen**: it is a DisplayLink USB display (`17e9:ff1a`), which the kernel cannot drive, and Elgato Studio is a WinUI 3 app that Wine cannot run. | The `evdi` kernel module and DisplayLink Manager (AUR `evdi-dkms`, `displaylink`), so it is a 1024x600 monitor in Hyprland, the QPrompt teleprompter from Flathub, and a bar widget that turns its screen off ([`components/prompter`](components/prompter/README.md)). |
| **MiraBox Stream Dock** has only Windows and macOS apps, and its hidraw node is root-only. | The Windows app in its own Wine prefix with a launcher and menu entry, a bar widget that shows or hides it like the macOS menu bar item, and a udev rule giving the logged-in user the dock ([`components/stream-dock`](components/stream-dock/README.md)). |
| **Packages** the components need are not installed by default. | `openrgb`, `steam-devices` (controller access), `protontricks`, `usb_modeswitch` and `logitech-trueforce-dkms` (G923), `python-evdev` and `python-vdf` (`scripts/packages.sh`). |

### Desktop and Steam

| Problem on stock Omarchy | What this repository adds |
| --- | --- |
| **Renamed autostart files still run**: systemd's autostart generator launches every file in `~/.config/autostart`, so OpenRGB and Delta started twice, and Delta opened its window. | Retired entries are moved out of that folder, and both apps run as user services (`openrgb.service`, `delta-center.service`). |
| **Steam started twice** at login. | A single startup path (`components/steam/install.sh`), and `login` in `config/machine.json` says whether Steam and Sunshine start at login at all (`components/login-apps`). |
| **The PS button does nothing** on the desktop. | The [ps5-steam-big-picture](https://github.com/ErickWendel/ps5-steam-big-picture) helper: PS opens Big Picture when no game runs. |
| **The HDMI monitor is the main one**: Hyprland lays monitors out in the order the GPU reports them, so the HDMI monitor sat on the left, took focus at login, and Steam opened there. | `displays.lua` puts the DisplayPort monitor at the left with focus and lines the others up to its right, whatever is plugged in ([`components/hypr`](components/hypr)). |
| **A second account cannot share your Steam**: Wine refuses Proton prefixes owned by another user, and your launch options and shortcuts point into your home. | A passwordless `guest` account with a clean Omarchy desktop on the same Steam install: Big Picture opens at login, it sees only your Steam folder and wrappers, and gets its own copies of the Proton prefixes ([`components/steam-guest`](components/steam-guest/README.md)). |
| **Windows are gone after a reboot**: Hyprland has no session restore. | The [omarchy-last-session](https://github.com/asmyshlyaev177/omarchy-last-session) shell plugin, pinned to a reviewed commit: windows reopen on their workspace and monitor at login, terminals in their folder, browsers with their tabs ([`components/last-session`](components/last-session/README.md)). |
| **Fullscreen is lost when a window closes**: Hyprland does not give it back to the window underneath, such as Big Picture after a game or a game after its launcher. | The `fullscreen-restore` user service ([`components/hypr`](components/hypr)). |
| **Black screen in Proton games set to a non-native resolution**: Proton's fake mode change adds an empty fullscreen window over the game. | `omarchy-match-resolution`, a Steam launch option that writes the current monitor's resolution into the game's settings before launch, plus Forza Horizon 5 window rules (`components/hypr/gaming.lua`). |
| **Steam VR games do not reach a Meta Quest 3**: Meta's PC app has no Linux version. | WiVRn streams to the headset over Wi-Fi and xrizer runs OpenVR games on it without SteamVR ([`components/quest-vr`](components/quest-vr/README.md)). |
| **"Processing Vulkan shaders" for Mortal Kombat 1 and Forza Horizon 5 every few days**: both ran on Proton Experimental, and Steam files shader caches under the Proton build, so its weekly updates could make Steam re-download and replay 90k–200k pipelines. | `components/steam/install.sh` pins both games, and Cyberpunk 2077, to stable Proton 11 (`pin_proton.py`, with Steam closed; it creates Steam's Proton override list on a fresh install). |
| **Forza Horizon 5 and Mortal Kombat 1 close right after Play**: Proton 11 had been installed from the Steam guest's session, so its files belonged to the guest, and Proton fails with `PermissionError` when it chmods them after an update. | `components/steam/repair-proton-owner` swaps in a copy owned by you, with no root. It runs at login (`repair-proton-owner.service`) and from `components/steam/install.sh`; `scripts/doctor.sh` checks for it. |
| **A game draws a 1920x1080 picture on the ultrawide** (Assetto Corsa, Forza Horizon 5): XWayland had no primary monitor, so Wine took the HDMI one. | `components/hypr/displays.lua` makes the main monitor XWayland's primary, at login and whenever a monitor is added or removed. |
| **US International dead keys accent every letter**: `it's` becomes `itś`, `"abc"` becomes `äbc` and `'c` becomes `ć`, unless you press Space after the quote. | A compose table that keeps only the Portuguese, Spanish and English accents (`'a á`, `'c ç`, `~a ã`, `~n ñ`, `^e ê`, `` `a à``, `"u ü`) and types every other key after a quote as is ([`components/keyboard`](components/keyboard/README.md)). |
| **The USB keyboard cannot wake the machine from suspend**: the keyboard may wake it, but the hubs above it may not, so a key press never ends a suspend. A Bluetooth keyboard is no alternative: with the radio allowed to wake the machine, the roBa keyboard's reconnect attempts woke it by itself after about 30 seconds. | A sleep hook that lets USB keyboards, and only the hubs above them, wake the machine before each suspend ([`components/keyboard-wake`](components/keyboard-wake/README.md)). |
| **The laptop wakes by itself in a bag**: suspended with the lid closed on battery, it woke within a minute and stayed on, fans spinning. | Closing the lid on battery hibernates instead, with hibernation set up by Omarchy's `omarchy-hibernation-setup` and the NVIDIA hibernate services enabled; on external power the lid is still left to Omarchy ([`components/lid-hibernate`](components/lid-hibernate/README.md)). |
| **About an hour on battery, even in power-saver**: idle on battery it drew 43 W. Hyprland kept the RTX 5080 awake by opening every GPU, and the panel ran at 240 Hz and full brightness. | On battery the laptop panel runs at 60 Hz and brightness is capped at 50%; both come back on external power. A login with no external monitor starts Hyprland on the AMD GPU only, so the NVIDIA GPU powers off and games still use it through PRIME offload ([`components/battery-saver`](components/battery-saver/README.md)). |
| **Every game installed twice**: the laptop (RTX 5080) needed its own copy of games already on the desktop's 4 TB disk. | The desktop shares `/wdblack_4TB` over NFSv4 with the laptop only; the laptop mounts it at the same path on demand with a local cache, games can be downloaded for a trip and sync back home, the desktop stays awake while it is mounted, Netdata and a bar widget show both sides, and the laptop's Steam picks up the desktop's games, shortcuts, Proton builds and launch options from the share every 5 minutes ([`components/nas`](components/nas/README.md)). |
| **Emulators missing from the app launcher**: EmuDeck writes menu entries indented with tabs, which Omarchy's launcher skips. | Validated menu entries generated from [`manifest.json`](components/emulators/manifest.json). |
| **PCSX2 controllers misrouted**: PCSX2 runs as a native Wayland window, which Steam cannot see, so Steam sends controller input to Big Picture behind the game. | The `omarchy-pcsx2` wrapper forces XWayland; its shortcuts run without Steam Input, with pause-menu hotkeys on the controller (`components/pcsx2`). |
| **Elgato Key Lights have no Linux app, and the Key Light Air MK.2 dropped its HTTP API**: Control Center is Windows/macOS only, and the MK.2 firmware replaced the plain-HTTP API with JSON-RPC over a mutual-TLS WebSocket that needs an Elgato-signed client certificate. | The [`nille.elgato-keylight`](https://github.com/nille/omarchy-elgato-keylight) bar widget for the HTTP lights, plus a localhost bridge (`omarchy-elgato-mk2-bridge`) and a client cert minted from Elgato's own PKI so the same widget controls the MK.2 over Wi-Fi ([`components/elgato-mk2`](components/elgato-mk2/README.md)). |
| **The LG air conditioner has no Linux app or Omarchy widget**: LG ThinQ is a phone app, and the existing Omarchy integrations need Home Assistant. | `omarchy-thinq`, a standard-library client for LG's official ThinQ Connect API (personal access token), and the `erickwendel.thinq-ac` bar widget for power, temperature, mode and fan ([`components/thinq-ac`](components/thinq-ac/README.md)). |

### Games under Proton

| Problem on stock Omarchy | What this repository adds |
| --- | --- |
| **Assetto Corsa with Content Manager and Custom Shaders Patch (CSP)**: CSP fails to start on Proton 10, crashes without the Segoe UI font, and Steam refuses to relaunch while Content Manager's Wine processes stay alive. | A Proton 9.0 prefix with the needed Windows components, the CSP fonts, a launch wrapper that cleans up on exit, and a window rule for Content Manager ([`components/assetto-corsa`](components/assetto-corsa/README.md)). |
| **G923 rev lights in Forza Horizon 5**: `logi-tf-sim` lights them from telemetry but does not read Forza's Data Out packets. | A launch wrapper that converts Data Out to the driver's relay datagram while the game runs ([`components/forza-horizon-5`](components/forza-horizon-5/README.md)). |
| **NFS Underground 2 with Pinnacle of View** loads ReShade as a Windows Vulkan layer, which Wine's built-in `vulkan-1.dll` ignores. | The Khronos `vulkan-1.dll`, a patched DXVK and the ReShade layer registered in the prefix ([`components/nfsu2`](components/nfsu2/README.md)). |
| **DLSS 5 in PS2 games**: the Linux NVIDIA driver answers NGX feature 18 with `NotImplemented`, and Windows PCSX2 under Proton has no Qt ICU, a broken shader compiler and a crashing `_aligned_realloc`. | Windows PCSX2 2.8.1 with the DLSSNR Linux add-on, Microsoft `d3dcompiler_47.dll` and `ucrtbase.dll`, and a launcher that sizes the game window to the depth buffer ([`components/pcsx2-dlss5`](components/pcsx2-dlss5/README.md)). |

## Restore the system

### 1. Before you run setup

On the fresh Omarchy install:

1. Log in to the Hyprland desktop (setup starts user services in the session).
2. Install Steam and sign in, enable **Settings → Interface → Run Steam when
   my computer starts**, and install the games you play (Forza Horizon 5,
   Assetto Corsa). Setup works without them, but Steam modules only configure
   what is installed.
3. Copy the private files back. Setup reads them from these paths:

   | File | Where | Used by |
   | --- | --- | --- |
   | Delta runtime `delta-center-linux-compat-2.0.11-x64.tar.gz` | any path, passed with `--delta-archive` | Delta |
   | PCSX2 AppImage, made executable | `~/Applications/pcsx2-Qt.AppImage` | PCSX2 |
   | PS2 BIOS, ROMs, other emulators | where PCSX2/EmuDeck expect them (`/wdblack_4TB/Emulation`) | PCSX2 |
   | Content Manager | `$GAMES_SETUP_DIR/content-manager/Content Manager.exe` (or `AC_CM_EXE`) | Assetto Corsa |
   | CSP fonts | `$GAMES_SETUP_DIR/assetto-corsa/ac-fonts.zip` (or `AC_FONTS_ZIP`) | Assetto Corsa |
   | Pinnacle of View, extracted ([Nexus](https://www.nexusmods.com/needforspeedunderground2/mods/111?tab=description)) | `$GAMES_SETUP_DIR/nfsu2/PinancleofView*/` | NFS Underground 2 |
   | LunarG Vulkan Runtime components zip | `$GAMES_SETUP_DIR/nfsu2/vulkan-runtime-components.zip` | NFS Underground 2 |
   | PCSX2 2.8.1 for Windows, `d3dcompiler_47.dll`, iMMERSE | `$GAMES_SETUP_DIR/pcsx2-windows/` | PCSX2 with DLSS 5 |
   | DLSSNR Linux add-on and forwarder | `$GAMES_SETUP_DIR/dlssnr-linux/` | PCSX2 with DLSS 5 |

   Rebuild the Delta archive from the driver repository if you lost it; its
   README explains how (`npm run assemble:linux`, then `tar`).

### 2. Run setup

```bash
git clone https://github.com/ErickWendel/omarchy-gaming-setup.git ~/Work/omarchy-gaming-setup
```

```bash
cd ~/Work/omarchy-gaming-setup
```

```bash
./setup.sh --delta-archive /path/to/delta-center-linux-compat-2.0.11-x64.tar.gz
```

Setup asks for your sudo password, installs the missing packages, and closes
Steam before it edits Steam's files. It prints `Modules that need attention`
for anything it could not finish, such as a missing private file, game or
device; the other modules still install. Fix what it reports and run
`./setup.sh` again: it is idempotent, and modules already in place make no
changes. Once the Delta runtime is installed, later runs no longer need
`--delta-archive`.

To preview the changes first, run `./setup.sh --dry-run`.

### 3. Reboot and check

The handbrake's kernel option and the login services take effect after a
reboot. Then:

```bash
./setup.sh --check
```

It prints `OK`/`WARN`/`FAIL` lines for each module and exits nonzero while
anything needs attention, ending with the modules to fix.

### 4. One-time manual steps

These cannot be scripted. Do them once, then rerun `./setup.sh`:

- **PCSX2**: start it once (`~/.local/bin/omarchy-pcsx2`) so it creates
  `PCSX2.ini`, and set the BIOS folder. Recreate the emulator shortcuts with
  Steam ROM Manager/EmuDeck; setup then points them at the wrapper.
- **Emulators**: EmuDeck writes its menu entries with every line indented by
  a tab, so Omarchy's launcher does not list them. Setup replaces them with
  validated entries whose drive launchers are resolved under the games disk
  (`GAMES_DISK_UUID`); entries whose launcher is missing (disk not mounted) are skipped.
  Rerun `./setup.sh` after an EmuDeck update recreates the broken entries.
  Steam shortcuts for the emulators are not generated: the emulators are
  started from Omarchy's launcher.
- **Assetto Corsa**: create the Proton prefix with GE-Proton9-20 as described
  in [`components/assetto-corsa/README.md`](components/assetto-corsa/README.md#new-prefix-manual-once).
  For the DualSense, disable Steam Input for the game and pick the Xbox 360
  preset in Content Manager (same README).
- **Forza Horizon 5**: select Manual with Clutch in the game to see the G29
  gear bindings.
- **Multiple Steam accounts**: set `STEAM_USER_ID` in `config/machine.env`
  (copy `config/machine.example.env`).

Then verify the hardware with [`TESTING.md`](TESTING.md).

## Modules

`./setup.sh` runs these in order. Each also runs alone, and most accept
`install`, `check` and `dry-run`:

| Module | Script | What it manages |
| --- | --- | --- |
| Packages | `scripts/packages.sh` | `openrgb`, `steam`, `steam-devices`, `protontricks`, `python-evdev`, `python-vdf` and tools; optional AUR `new-lg4ff-dkms-git` and `oversteer` |
| OpenRGB | `scripts/openrgb.sh` | `static-green` profile, `openrgb.service`, retires XDG autostart |
| Delta | `scripts/delta.sh` | runtime from the archive, USB udev rule, hidden `delta-center.service` |
| G29 wheel | [`components/g29`](components/g29/README.md) | udev switch from PS4 mode to native mode, wheel access rule |
| G923 wheel (Xbox edition) | [`components/g923`](components/g923/README.md) | `logitech-trueforce-dkms` options (force engine) and a check that it switched the wheel from Xbox mode to PC mode |
| Handbrake | [`components/handbrake`](components/handbrake/README.md) | kernel quirk (Limine), raw-device hide rule, joystick bridge service |
| Keyboard | [`components/keyboard`](components/keyboard/README.md) | US International layout (`~/.config/hypr/keyboard.lua`) with dead keys limited to PT-BR, ES and EN accents (`accents.XCompose`, included from `~/.XCompose`) |
| Keyboard wake | [`components/keyboard-wake`](components/keyboard-wake/README.md) | `omarchy-keyboard-wake` sleep hook: USB keyboards and the hubs above them may wake the machine from suspend |
| Lid hibernate | [`components/lid-hibernate`](components/lid-hibernate/README.md) | hibernation (swapfile, `resume=` boot option), `nvidia-hibernate` and `nvidia-resume` services, logind `HandleLidSwitch=hibernate` (on battery) |
| Battery saver | [`components/battery-saver`](components/battery-saver/README.md) | `battery-saver.service` (60 Hz and 50% brightness on battery), `~/.config/hypr/battery-saver.lua`, `~/.config/uwsm/env.d/40-omarchy-gaming-igpu-only` (NVIDIA GPU off at logins without an external monitor) |
| Games disk sharing | [`components/nas`](components/nas/README.md) | role from `config/machine.json`: NFSv4 exports, sleep guard and Netdata parent (desktop); automounts, FS-Cache and Netdata child (laptop); Games share bar widget on both |
| Elgato Prompter | [`components/prompter`](components/prompter/README.md) | AUR `evdi-dkms` and `displaylink`, `displaylink.service`: the Prompter becomes a Hyprland monitor; QPrompt teleprompter (Flatpak); `erickwendel.prompter` bar widget and `omarchy-prompter-screen` to turn its screen on and off; `~/.config/hypr/prompter.lua` starts it off |
| Hyprland | `components/hypr/install.sh` | `~/.config/hypr/gaming.lua` (Forza window rules), `~/.config/hypr/displays.lua` (monitor layout) |
| Emulator menu entries | `components/emulators/emulators.sh` | emulator saves kept on the games disk for both PCs (`saves.py`); validated `omarchy-gaming-<id>.desktop` entries from [`manifest.json`](components/emulators/manifest.json); retires EmuDeck's tab-indented entries and listed duplicates |
| Session restore | [`components/last-session`](components/last-session/README.md) | `omarchy-last-session` shell plugin pinned to v0.4.7 (`b4f1b0a`) and enabled |
| Stream Dock | [`components/stream-dock`](components/stream-dock/README.md) | Windows MiraBox Stream Dock app in a Wine prefix, launcher, menu entry, a udev rule for USB `5548:*`, the `erickwendel.stream-dock` bar widget to show or hide it, and a hidden start at login (`stream-dock.service`) |
| LG air conditioner | [`components/thinq-ac`](components/thinq-ac/README.md) | `omarchy-thinq` (LG ThinQ Connect API client) and the `erickwendel.thinq-ac` bar widget; linking the LG account is the interactive `omarchy-thinq setup` |
| Login apps | `components/login-apps/login-apps.sh` | whether Steam and Sunshine start at login, from `login` in `config/machine.json` (`false` keeps an app out, `true` checks it is there, unset leaves it alone) |
| Steam | `components/steam/install.sh` | no duplicate Steam launch at login, `omarchy-match-resolution` launch option (Forza Horizon 5, Cyberpunk 2077, FIFA 23; Cyberpunk also skips REDlauncher; Assetto Corsa and Competizione run it from `ac-steam-wrapper`) |
| PCSX2 | `components/pcsx2/install.sh` | `omarchy-pcsx2` wrapper (per-user AppImage extraction, 360° wheel range while PCSX2 runs, settings shared with the Steam guest through `/wdblack_4TB/Emulation/storage/pcsx2/omarchy-shared-settings`), `PCSX2.ini` settings, Burnout 3 3440x1440 patch, shortcuts without Steam Input; `check.sh` reports udev rules, controller access, Steam Input per shortcut |
| Assetto Corsa | [`components/assetto-corsa`](components/assetto-corsa/README.md) | Content Manager, CSP fonts, Proton 9.0, launch wrapper, prefix components |
| Quest VR | [`components/quest-vr`](components/quest-vr/README.md) | AUR WiVRn and xrizer, port 9757 open to the home network, reset view on the G923 in both Assetto Corsa games; stream quality is set on the headset |
| Forza Horizon 5 | [`components/forza-horizon-5`](components/forza-horizon-5/README.md) | `omarchy-forza-rev-lights` launch option: Data Out telemetry to `logi-tf-sim` for the G923 rev lights |
| NFS Underground 2 | [`components/nfsu2`](components/nfsu2/README.md) | Pinnacle of View files, patched DXVK, Khronos `vulkan-1.dll`, ReShade Vulkan layer and prefix overrides |
| NFS Most Wanted | [`components/nfsmw`](components/nfsmw/README.md) | non-Steam shortcut on UMU-Proton 10, Microsoft `d3dcompiler_47` for the repack's ReShade, optional Pinnacle of View (with revert), prefix overrides, G923 wheel bridge and launch wrapper |
| F1 2020 | [`components/f1-2020`](components/f1-2020/README.md) | G923 brake rebound to the axis Wine gives it, UDP telemetry on, rev-light bridge service for logi-tf-sim |
| GTA VI | [`components/gta6`](components/gta6/gta6.sh) | umu-launcher and the script its Steam shortcut runs; the game and VODKA come from the games disk, shared or downloaded |
| PCSX2 with DLSS 5 | [`components/pcsx2-dlss5`](components/pcsx2-dlss5/README.md) | Windows PCSX2 2.8.1 in its own prefix, ReShade with DLSSNR Linux and iMMERSE Launchpad, Microsoft runtime DLLs, `omarchy-pcsx2-dlss5` launcher |
| Steam helper | `components/steam/helper.sh` | pinned `ps5-steam-big-picture` monitor service |
| Steam guest account | [`components/steam-guest`](components/steam-guest/README.md) | `STEAM_GUEST_USER` account with no password, sudo or SSH: a clean Omarchy desktop on your Steam install (one Steam to maintain), own copies of the Proton prefixes |

Games live on the games disk (`GAMES_DISK_MOUNT`, `/wdblack_4TB`): Steam's
default library in `SteamLibrary`, other PC games in `Games` and EmuDeck in
`Emulation`. Steam's Protons and runtimes are in `SteamLibrary` too; the
1TB system disk keeps only custom Protons (`compatibilitytools.d`) and the
non-Steam shortcuts' prefixes.

`./setup.sh --check` also reports whether the old `GExtended` disk is mounted
read-write at `GEXTENDED_MOUNT`, writable and free of recorded ext4 errors
(`scripts/storage.sh check`), and whether the user desktop entries validate.
No setup module writes to `GExtended`, and setup never formats, repairs or
remounts a filesystem.

If `GExtended` turns read-only, repair it in place; no files are copied or
moved, and the UUID and mount point stay the same:

```bash
scripts/storage.sh diagnose
```

```bash
scripts/storage.sh fsck
```

`fsck` unmounts the disk through udisks, runs a read-only `e2fsck -fn`, and
lets `e2fsck` fix problems only after you type `REPAIR`; then it mounts the
disk again. The disk is not backed up first, so copy anything irreplaceable
off it before you type `REPAIR`. Plugging the drive into a USB 3 port on the
PC rather than a hub avoids the power drops that can make ext4 turn the
mount read-only.

Safety rules shared by every module:

- User files are backed up under `~/.local/state/omarchy-gaming-setup/backups`
  before they are replaced. System files (`/etc`, `/usr/local`) are installed
  with sudo; the G29, handbrake and Steam guest modules have an `uninstall` action.
- A missing optional device, game or private file fails only its own module.
- Retired autostart entries are moved out of `~/.config/autostart`, because
  systemd's XDG autostart generator launches every file there, whatever its
  name.
- Nothing under `/usr/share/omarchy` is edited.

## Tests

```bash
for test in tests/*.sh; do bash "$test"; done
```

```bash
python3 -m unittest discover -s tests -p 'test_*.py'
```

The shell tests run against a temporary home directory and fake system
commands, so they never touch the real machine.

## Backlog

The original issue bodies are kept under [`planning/issues`](planning/issues).
The storage issue was narrowed from a copy-off-and-reformat migration to the
in-place check and repair above.
`scripts/apply-fast-fixes.sh` is kept for older notes and now runs
`./setup.sh`.

## License

[MIT](LICENSE)
