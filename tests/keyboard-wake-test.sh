#!/usr/bin/env bash
# Keyboard wake component: the sleep hook enables wakeup on USB keyboards and
# the hubs above them only, ignores hibernation and post, and
# install/check/uninstall work.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
dir="$repo_dir/components/keyboard-wake"
hook="$dir/omarchy-keyboard-wake"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Fake sysfs: keyboard 3-1.3 under hub 3-1 and root hub usb3; a Bluetooth radio
# 5-2 and an RGB controller 5-1 (HID, not a keyboard) under root hub usb5.
sysfs="$root/sys"
mkdir -p "$sysfs/bus/usb/devices"
usb_dev() { # path, then the interface class/subclass/protocol of its interface
  local path="$sysfs/devices/pci0000:00/$1" name=${1##*/}
  mkdir -p "$path/power" "$path/$name:1.0"
  echo disabled >"$path/power/wakeup"
  printf '%s\n' "$2" >"$path/$name:1.0/bInterfaceClass"
  printf '%s\n' "$3" >"$path/$name:1.0/bInterfaceSubClass"
  printf '%s\n' "$4" >"$path/$name:1.0/bInterfaceProtocol"
  ln -s "$path/$name:1.0" "$sysfs/bus/usb/devices/$name:1.0"
}
for hub in usb3 usb5; do
  mkdir -p "$sysfs/devices/pci0000:00/$hub/power"
  echo disabled >"$sysfs/devices/pci0000:00/$hub/power/wakeup"
done
usb_dev usb3/3-1 09 00 00
usb_dev usb3/3-1/3-1.3 03 01 01
usb_dev usb5/5-2 e0 01 01
usb_dev usb5/5-1 03 00 00
wakeup() { cat "$sysfs/devices/pci0000:00/$1/power/wakeup"; }
all_disabled() {
  local d
  for d in usb3 usb3/3-1 usb3/3-1/3-1.3 usb5 usb5/5-1 usb5/5-2; do
    [[ $(wakeup "$d") == disabled ]] || return 1
  done
}

export KEYBOARD_WAKE_SYSFS="$sysfs"
unset SYSTEMD_SLEEP_ACTION

"$hook" pre hibernate 2>/dev/null
all_disabled || fail "hook acted on hibernate"
"$hook" post suspend 2>/dev/null
all_disabled || fail "hook acted on post"

"$hook" pre suspend 2>/dev/null || fail "pre suspend exited nonzero"
[[ $(wakeup usb3/3-1/3-1.3) == enabled ]] || fail "keyboard wakeup not enabled"
[[ $(wakeup usb3/3-1) == enabled ]] || fail "keyboard's hub wakeup not enabled"
[[ $(wakeup usb3) == enabled ]] || fail "keyboard's root hub wakeup not enabled"
[[ $(wakeup usb5) == disabled && $(wakeup usb5/5-1) == disabled && $(wakeup usb5/5-2) == disabled ]] ||
  fail "wakeup enabled on a device that is not a keyboard"

# No keyboard connected: the hook still succeeds.
KEYBOARD_WAKE_SYSFS="$root/empty" "$hook" pre suspend 2>/dev/null || fail "hook failed without a keyboard"

# Install, check and uninstall into a fake destination.
export KEYBOARD_WAKE_HOOK_DST="$root/system-sleep/omarchy-keyboard-wake" KEYBOARD_WAKE_SUDO=
"$dir/keyboard-wake.sh" check >/dev/null && fail "check passed before install"
"$dir/keyboard-wake.sh" dry-run >/dev/null
[[ ! -e $KEYBOARD_WAKE_HOOK_DST ]] || fail "dry-run installed the hook"
"$dir/keyboard-wake.sh" install >/dev/null || fail "install failed"
[[ -x $KEYBOARD_WAKE_HOOK_DST ]] || fail "hook not executable"
"$dir/keyboard-wake.sh" check >/dev/null || fail "check failed after install"
"$dir/keyboard-wake.sh" uninstall >/dev/null || fail "uninstall failed"
[[ ! -e $KEYBOARD_WAKE_HOOK_DST ]] || fail "uninstall left the hook"
echo "keyboard-wake tests passed"
