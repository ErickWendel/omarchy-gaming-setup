#!/usr/bin/env bash
# Wake from suspend with a wired USB keyboard: install|check|dry-run|uninstall.
# install and uninstall use sudo; the hook applies from the next suspend.
# check and dry-run change nothing.
set -uo pipefail

component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
action=${1:-check}
hook_src="$component_dir/omarchy-keyboard-wake"
hook_dst=${KEYBOARD_WAKE_HOOK_DST:-/usr/lib/systemd/system-sleep/omarchy-keyboard-wake}
sysfs=${KEYBOARD_WAKE_SYSFS:-/sys}
sudo_cmd=${KEYBOARD_WAKE_SUDO-sudo}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR keyboard-wake: %s\n' "$*" >&2; exit 1; }
same() { [[ -r $2 ]] && cmp -s "$1" "$2"; }

# Print the USB device name (such as 3-1.3) of each connected USB keyboard.
keyboards() {
  local intf
  for intf in "$sysfs"/bus/usb/devices/*:*; do
    [[ $(cat "$intf/bInterfaceClass" 2>/dev/null) == 03 &&
       $(cat "$intf/bInterfaceSubClass" 2>/dev/null) == 01 &&
       $(cat "$intf/bInterfaceProtocol" 2>/dev/null) == 01 ]] || continue
    basename -- "$(readlink -f "$intf/..")"
  done | sort -u
}

check_component() {
  local failures=0 found
  if same "$hook_src" "$hook_dst" && [[ -x $hook_dst ]]; then
    say "OK   keyboard-wake: sleep hook installed ($hook_dst)"
  else
    say "FAIL keyboard-wake: sleep hook missing or outdated: $hook_dst"; failures=1
  fi
  found=$(keyboards | paste -sd ' ')
  if [[ -n $found ]]; then
    say "OK   keyboard-wake: USB keyboard connected on $found"
  else
    say "INFO keyboard-wake: no USB keyboard connected"
  fi
  return "$failures"
}

case $action in
  install)
    [[ -r $hook_src ]] || die "component file is missing: $hook_src"
    if same "$hook_src" "$hook_dst"; then
      say "Sleep hook already installed"
    else
      $sudo_cmd install -Dm755 "$hook_src" "$hook_dst" || die "cannot install $hook_dst"
      say "Installed $hook_dst; it applies from the next suspend"
    fi
    check_component
    ;;
  uninstall)
    if [[ -e $hook_dst ]]; then
      $sudo_cmd rm -f -- "$hook_dst" || die "cannot remove $hook_dst"
      say "Removed $hook_dst. Reboot to return the USB wake settings to their defaults."
    else
      say "Sleep hook is not installed"
    fi
    ;;
  dry-run)
    say "Install sleep hook: $hook_dst"
    say "Before each suspend it lets USB keyboards, and the hubs above them, wake the machine"
    ;;
  check) check_component ;;
  *) die "unknown action '$action' (install|check|dry-run|uninstall)" ;;
esac
