# MiraBox Stream Dock

MiraBox ships Stream Dock only for Windows and macOS. This component runs the
Windows app under Wine, in its own prefix, and lets the logged-in user open
the dock.

| Piece | Where |
| --- | --- |
| Windows app, installed silently from the MSI | `~/.local/share/stream-dock/prefix` (`C:\Program Files (x86)\StreamDock`) |
| Launcher | `~/.local/bin/omarchy-stream-dock` |
| App menu entry "Stream Dock" | `~/.local/share/applications/omarchy-stream-dock.desktop` |
| udev rule: `uaccess` on USB vendor `5548` | `/etc/udev/rules.d/71-omarchy-stream-dock.rules` |
| Bar widget, in place of the macOS menu bar item | `~/.config/omarchy/plugins/erickwendel.stream-dock`, on the right of the bar |
| Show, hide and status helper the widget calls | `~/.local/bin/omarchy-stream-dock-ctl` |
| Hidden start at login | `~/.config/systemd/user/stream-dock.service`, enabled |
| Wine's tray stand-in window turned off | `ShowSystray=0` under `HKCU\Software\Wine\Explorer` in the prefix |

The installer is not committed. Download `Stream-Dock-Installer_Windows.msi`
from MiraBox into `~/Downloads`, or point `STREAM_DOCK_MSI` at it.

```bash
components/stream-dock/stream-dock.sh install   # uses sudo for the udev rule
components/stream-dock/stream-dock.sh check
```

Without the rule the dock's hidraw node is root-only (`crw-------`), and the
app opens but finds no device. After installing the rule, unplug and replug
the dock if `check` still reports it inaccessible.

## The bar widget

The grid icon is filled while Stream Dock runs with a dock connected, and
outlined otherwise.

- **Left click** shows the Stream Dock window on the current workspace, or
  hides it in the special workspace `streamdock`. If the app is not running,
  or you closed its window, it starts Stream Dock: the app allows one copy,
  and starting it again brings back the running one's window.
- **Right click** opens a menu with the dock's state, Show or Hide, and Quit,
  which stops everything in the prefix (`wineserver -k`).

At login, `stream-dock.service` runs `omarchy-stream-dock-ctl start-hidden`:
a named Hyprland window rule sends the splash screen and main window straight
to `special:streamdock`, so nothing flashes on screen, and the rule is removed
once the main window is there. Only the bar icon shows; the dock works at
once. Opening Stream Dock later from the app launcher or the icon shows the
window as usual.

Closing the window with its X keeps Stream Dock running in the background,
as on Windows and macOS, so the dock's buttons keep working.

Without an X11 tray on the desktop, Wine draws the app's tray icon in a small
window of its own (`explorer.exe`, 128×20). The widget replaces it, so install
turns that window off; this applies from the next Stream Dock start.

`uninstall` removes the bar widget, helper, launcher, menu entry and rule but
keeps the prefix,
which holds your profiles.

Tested with the dock that reports `5548:6670` ("355 35549"), Wine 11.23.
