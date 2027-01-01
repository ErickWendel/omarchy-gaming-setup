# Battery saver: more than an hour on battery

On 2026-12-30 the MSI Vector A16 HX estimated under an hour on battery while
idle in the `power-saver` profile. It drew 43 W with nothing running:

| Cause | Measured |
|---|---|
| The RTX 5080 never powered off: Hyprland was the only process holding it open, because aquamarine opens every GPU at start. The laptop panel runs on the Radeon 610M. | NVIDIA reported 7 W at P8, and its memory stayed powered |
| The panel ran at 240 Hz | 43 W at 240 Hz, 37 W at 60 Hz |
| Brightness at 100% | not measured |

Two other limits can't be fixed in software. The battery holds 56.9 of its
87.4 Wh design capacity (65%), and the charge limit stops it at 80%. The Ryzen 9
8940HX is a 16-core desktop-class chip that uses 15-20 W even at idle.

## What it does

`battery-saver.sh install` (no sudo; does nothing on a machine without a
battery):

1. **`battery-saver.service`** (user service, `battery-saver watch`). It
   watches UPower's `OnBattery`. On battery it picks the slowest mode of at
   least 60 Hz at the panel's current resolution. It writes that mode to
   `~/.local/state/omarchy-gaming-setup/battery-saver-mode`, reloads Hyprland,
   and lowers the brightness to 50% if it is higher. Back on external power it
   removes the file, reloads Hyprland so the monitor panel's saved mode (240 Hz)
   applies again, and restores the brightness. The brightness is restored only
   if it wasn't changed while on battery. It also switches the MSI EC profile
   to Battery (`eco`) through the MSI Control widget's helper
   (`sudo -n /usr/local/bin/msi-ec-control`). The EC keeps its profile across
   reboots, so Performance stayed on with the charger out. The previous profile
   is restored on external power, unless you picked another one on battery.
2. **`~/.config/hypr/battery-saver.lua`**, loaded after Omarchy's monitor
   settings. It applies the mode from that file, but only while on battery. A
   config reload or the monitor panel would otherwise put 240 Hz back, and a
   file left behind by a stopped service never slows the panel on external
   power.
3. **`~/.config/uwsm/env.d/40-omarchy-gaming-igpu-only`**, read when you log
   in. If the laptop panel is the only display connected and another GPU uses
   the `nvidia` driver, it sets `AQ_DRM_DEVICES=/dev/dri/cardN` to the panel's
   GPU. It also gives Hyprland only Mesa's EGL
   (`__EGL_VENDOR_LIBRARY_FILENAMES`): with `AQ_DRM_DEVICES` alone, Hyprland still
   loaded `libEGL_nvidia` while listing EGL devices, and that held
   `/dev/nvidia0` open, so the GPU stayed `active`. `battery-saver.lua` gives
   every program Hyprland starts both EGL vendors back, and removes the
   restriction from systemd's environment for `uwsm-app` launches. With nothing
   holding the NVIDIA GPU open, the driver can put it in D3cold. Games still
   render on it: PRIME offload and `MESA_VK_DEVICE_SELECT` (see
   `omarchy-pcsx2`) use its render node, which Hyprland doesn't need.

## The MSI Control widget

The `erickwendel.msi-control` bar widget used to run `nvidia-smi` every 5
seconds for its power reading, and that woke the NVIDIA GPU every time. It now
reads the driver's runtime status first and reports 0 W without calling
`nvidia-smi` while the GPU is asleep.

## External monitors

On this laptop the HDMI port and two DisplayPorts (`card1-*`) belong to the
NVIDIA GPU. The USB-C DisplayPorts (`card2-DP-*`) belong to the AMD GPU. If a
monitor is connected at login, Hyprland opens both GPUs as before. If a monitor
is plugged into an NVIDIA port after a login without one, it stays dark: the
service shows a notification asking you to log out and back in. Monitors on
USB-C keep working either way.

## Check it

```bash
components/battery-saver/battery-saver.sh check
cat /sys/bus/pci/devices/0000:01:00.0/power/runtime_status   # "suspended" after a login without monitors
systemctl --user show-environment | grep AQ_DRM_DEVICES
journalctl --user -u battery-saver -f                         # unplug and plug back in
```

Undo it with `battery-saver.sh uninstall`. To change the rate or brightness, set
`BATTERY_SAVER_RATE` or `BATTERY_SAVER_BRIGHTNESS` in a service drop-in.
