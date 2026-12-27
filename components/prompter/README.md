# Elgato Prompter: a third monitor

The Elgato Prompter (USB `17e9:ff1a`, 1024x600) is a DisplayLink USB display.
Elgato's own app, Elgato Studio, is a WinUI 3 app that needs the Windows App
Runtime, so it cannot run under Wine or Proton. The Prompter does not need it to
be a screen, though: on Windows the DisplayLink driver that Studio installs
does that part, and Linux has the same driver.

`prompter.sh install` adds two AUR packages and enables the service:

- `evdi-dkms`: the `evdi` kernel module (built by DKMS for each kernel), which
  gives Hyprland a virtual monitor output.
- `displaylink`: Synaptics' closed-source DisplayLink Manager
  (`displaylink.service`), which compresses that output and sends it over USB.

With both, the Prompter shows up in `hyprctl monitors` as `DVI-I-<n>`
("IDI Elgato Prom."), with no Hyprland restart. `displays.lua`
([`../hypr`](../hypr)) lines it up to the right of the other monitors like any
other screen.

## QPrompt

The teleprompter app is [QPrompt](https://qprompt.app), installed from Flathub
for this user (`com.cuperino.qprompt`). The AUR build (`qprompt` 2.0.3) does
not start on Arch: it exits with code 255 and no message, because eight of its
QML files use `Material.*` without importing `QtQuick.Controls.Material`, which
Qt 6.12 rejects (`WheelSettingsOverlay.qml:59:17: Non-existent attached
object`). The Flatpak ships its own Qt (KDE runtime 6.11), so Arch's Qt updates
cannot break it.

To use it, open QPrompt from the app launcher, move its window to the Prompter
and make it fullscreen. If the text reads backwards on the glass, flip it in
QPrompt's **Orientation** menu.

## Turning the screen off

The **Prompter screen** bar widget (`erickwendel.prompter`, right side of the
bar) turns the Prompter's screen off and on with a click. It runs
`omarchy-prompter-screen toggle`, which disables the Prompter's Hyprland output:
DisplayLink stops sending and the Prompter's backlight goes off. Turning it back
on gives the output its preferred mode again, and `displays.lua` lines it up to
the right of the other monitors. The icon is dimmed and crossed out while the
screen is off, and the widget hides itself while the Prompter is unplugged. It
updates on Hyprland's monitor events, with no polling.

```bash
omarchy-prompter-screen status   # on, off or absent
omarchy-prompter-screen off
omarchy-prompter-screen on
```

The screen starts off at every login. `prompter.lua`, installed in
`~/.config/hypr` and required last from `hyprland.lua`, disables the output; it
has to come after `displays.lua` and the monitor panel's saved positions, which
would turn it back on. A Hyprland config reload also turns the screen off, even
while it is in use.

```bash
components/prompter/prompter.sh install  # sudo
components/prompter/prompter.sh check
```

Verified 2026-12-21: evdi 1.15.1 built for kernels 7.3.10-1-omarchy and
7.3.6-arch1-2, DisplayLink 6.4, the Prompter appeared as `DVI-I-1`
1024x600@60, and QPrompt (Flatpak 2.0.3) ran fullscreen on it. Disabling the
output turned the Prompter fully dark (backlight off), and enabling it brought
it back at 1024x600.

`displaylink` requires `evdi<1.16`, so an evdi update past 1.15 has to wait
for a matching `displaylink` release in the AUR. After a kernel update, DKMS
rebuilds `evdi`; if the Prompter goes blank, `dkms status evdi` shows whether
that build failed.
