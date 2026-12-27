# Keyboard wake: wake from suspend with the USB keyboard

On the MSI Vector A16 HX the wired USB keyboard (TRACER Gamma Ivory,
`1c4f:0002`, USB `3-1.3`) is allowed to wake the machine, but the hub it sits on
(`3-1`) and the root hub (`usb3`) are not, so a key press never ends a suspend.
The power button is out of reach behind the cables, so at the desk the keyboard
is the way to wake it.

`omarchy-keyboard-wake` is a systemd sleep hook, installed to
`/usr/lib/systemd/system-sleep/`. Before each suspend it enables wakeup on every
USB keyboard (boot keyboard interface, class `03/01/01`) and on each hub above
it, up to the root hub. Nothing else may wake the machine: not the dock, the
monitors' USB hubs or the MysticLight RGB controller. It does nothing on
hibernate, which powers USB off, and it never fails a suspend: a step that
cannot be done is logged (`journalctl -u systemd-suspend.service | grep
omarchy-keyboard-wake`).

```bash
components/keyboard-wake/keyboard-wake.sh install    # sudo
components/keyboard-wake/keyboard-wake.sh check
components/keyboard-wake/keyboard-wake.sh uninstall  # sudo; reboot to reset wakeup
```

In the bag, closing the lid on battery hibernates instead
([`../lid-hibernate`](../lid-hibernate/README.md)), so nothing can wake it there.

## Why not the Bluetooth keyboard

Tested on 2026-12-18 with the Bluetooth radio (MediaTek `0e8d:e616`, USB `5-2`)
allowed to wake the machine:

| Test | Result |
| --- | --- |
| Echo Dot connected | woke by itself about 4 s after suspending, before reaching its deepest state: the speaker's traffic |
| Echo Dot disconnected, roBa and MX Master 3S allowed to wake | woke by itself after 32–34 s (`Controller resume with wake event 0x1`, Bluetooth) |
| MX Master not allowed to wake (`bluetoothctl wake <mouse> off`) | still woke by itself after 32.5 s |
| roBa not allowed to wake either | stayed asleep 88 s until a key on the USB keyboard woke it (`wake event 0x0`, not Bluetooth) |

The roBa (ZMK) keyboard itself ends the suspend: the laptop drops the
connection when it sleeps, and the keyboard's attempt to reconnect about 30
seconds later wakes it. The radio does not report which device woke it, and a
real key press on roBa looks the same. roBa and the MX Master are left with
`WakeAllowed: no`; `bluetoothctl wake <address> on` turns it back on.

The monitors are left to their own no-signal standby: over DDC/CI the BenQ
GW2485TC accepts power off (`D6 05`) but then turns back on only with its
button, and the LG UltraWide ignores both power off and standby (`D6 04`).
