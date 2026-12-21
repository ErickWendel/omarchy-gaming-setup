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

The installer is not committed. Download `Stream-Dock-Installer_Windows.msi`
from MiraBox into `~/Downloads`, or point `STREAM_DOCK_MSI` at it.

```bash
components/stream-dock/stream-dock.sh install   # uses sudo for the udev rule
components/stream-dock/stream-dock.sh check
```

Without the rule the dock's hidraw node is root-only (`crw-------`), and the
app opens but finds no device. After installing the rule, unplug and replug
the dock if `check` still reports it inaccessible.

`uninstall` removes the launcher, menu entry and rule but keeps the prefix,
which holds your profiles.

Tested with the dock that reports `5548:6670` ("355 35549"), Wine 11.23.
