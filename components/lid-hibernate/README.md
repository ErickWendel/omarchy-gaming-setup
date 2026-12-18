# Lid hibernate: power off in the bag

Suspended with the lid closed on battery, the MSI Vector A16 HX woke by itself
within a minute (Dec 17: lid closed 13:41:19, suspended 13:41:52, awake again
13:42:53 with the lid still closed; Bluetooth reported a non-Bluetooth wake,
`Controller resume with wake event 0x0`) and stayed on in the bag with its fans
spinning. The machine only supports `s2idle`, which keeps the chipset, USB and
the wake sources powered.

With this component, closing the lid **on battery** hibernates: memory is
written to an encrypted swapfile and the machine powers off. Pressing the power
button boots it, asks for the disk password and restores the session. On
external power nothing changes: Omarchy's
`/etc/systemd/logind.conf.d/30-lid-external-power.conf` ignores the lid, and
suspend from the menu still suspends and the USB keyboard wakes it
([`../keyboard-wake`](../keyboard-wake/README.md)).

`lid-hibernate.sh install` (sudo):

1. runs Omarchy's `omarchy-hibernation-setup --force` if hibernation is not set
   up: a swapfile the size of RAM in a `/swap` Btrfs subvolume, the `resume=`
   boot option, the initramfs resume hook and a boot image rebuild;
2. enables `nvidia-hibernate.service` and `nvidia-resume.service`, which save
   and restore the RTX 5080's state (the driver already keeps video memory:
   `PreserveVideoMemoryAllocations=1`);
3. installs `/etc/systemd/logind.conf.d/40-omarchy-gaming-lid-hibernate.conf`
   (`HandleLidSwitch=hibernate`) and reloads logind, but only once the running
   kernel has `resume=`. Before that a hibernation would write an image the
   next boot ignores, losing the session, so the first install asks for a
   reboot and the lid setting goes in when install runs again.

```bash
components/lid-hibernate/lid-hibernate.sh install    # sudo; reboot, then run it again
components/lid-hibernate/lid-hibernate.sh check
components/lid-hibernate/lid-hibernate.sh uninstall  # lid suspends again; omarchy-hibernation-remove removes hibernation
```

Once set up, Hibernate also appears in Omarchy's system menu, which shows it
when `omarchy-hibernation-available` succeeds.

## The disk password needs a wired keyboard

Waking from hibernation, like a reboot, goes through the disk password screen.
It runs from the initramfs on the unencrypted boot partition, before Bluetooth
starts, so a Bluetooth keyboard such as roBa cannot type there: use the
built-in keyboard or a USB keyboard. roBa connects about a second after the
disk is unlocked and works from then on, including the lock screen. Putting
Bluetooth in the initramfs would place the keyboard's pairing keys on the
unencrypted partition, where they could be used to read the password as it is
typed, so this setup does not do it.
