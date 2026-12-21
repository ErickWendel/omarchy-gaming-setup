#!/usr/bin/env bash
# MiraBox Stream Dock under Wine: install|check|dry-run|uninstall.
# install runs the Windows MSI into its own Wine prefix and uses sudo for the
# udev rule. check and dry-run change nothing. uninstall keeps the prefix
# (profiles live there); delete it by hand to start over.
set -uo pipefail

component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
action=${1:-check}
msi=${STREAM_DOCK_MSI:-$HOME/Downloads/Stream-Dock-Installer_Windows.msi}
prefix=${STREAM_DOCK_PREFIX:-$HOME/.local/share/stream-dock/prefix}
exe="$prefix/drive_c/Program Files (x86)/StreamDock/StreamDock.exe"
rule_src="$component_dir/71-omarchy-stream-dock.rules"
rule_dst=${STREAM_DOCK_RULE_DST:-/etc/udev/rules.d/71-omarchy-stream-dock.rules}
bin_dst=${STREAM_DOCK_BIN_DST:-$HOME/.local/bin/omarchy-stream-dock}
desktop_dst=${STREAM_DOCK_DESKTOP_DST:-$HOME/.local/share/applications/omarchy-stream-dock.desktop}
sudo_cmd=${STREAM_DOCK_SUDO-sudo}
wine_cmd=${STREAM_DOCK_WINE:-wine}
sysfs=${STREAM_DOCK_SYSFS:-/sys}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR stream-dock: %s\n' "$*" >&2; exit 1; }
same() { [[ -r $2 ]] && cmp -s "$1" "$2"; }

# Print the hidraw node names of connected Stream Dock devices.
docks() {
  local d
  for d in "$sysfs"/class/hidraw/hidraw*; do
    grep -qi '^HID_ID=0003:00005548:' "$d/device/uevent" 2>/dev/null && basename -- "$d"
  done
}

check_component() {
  local failures=0 node found=
  if [[ -f $exe ]]; then say "OK   stream-dock: app installed ($prefix)"
  else say "FAIL stream-dock: app missing: $exe"; failures=1; fi
  if same "$rule_src" "$rule_dst"; then say "OK   stream-dock: udev rule installed ($rule_dst)"
  else say "FAIL stream-dock: udev rule missing or outdated: $rule_dst"; failures=1; fi
  if same "$component_dir/omarchy-stream-dock" "$bin_dst" && same "$component_dir/omarchy-stream-dock.desktop" "$desktop_dst"; then
    say "OK   stream-dock: launcher and menu entry installed"
  else say "FAIL stream-dock: launcher or menu entry missing or outdated"; failures=1; fi
  for node in $(docks); do
    found=1
    if [[ -r /dev/$node && -w /dev/$node ]]; then say "OK   stream-dock: device /dev/$node is accessible"
    else say "FAIL stream-dock: device /dev/$node is not accessible (replug it after installing the rule)"; failures=1; fi
  done
  [[ -n $found ]] || say "INFO stream-dock: no Stream Dock connected"
  return "$failures"
}

case $action in
  install)
    if [[ -f $exe ]]; then
      say "Stream Dock already installed in $prefix"
    else
      [[ -r $msi ]] || die "installer not found: $msi (download it from MiraBox or set STREAM_DOCK_MSI)"
      command -v "$wine_cmd" >/dev/null || die "wine is not installed"
      mkdir -p -- "$prefix" || die "cannot create $prefix"
      WINEPREFIX=$prefix WINEDEBUG=-all "$wine_cmd" wineboot -i >/dev/null 2>&1
      WINEPREFIX=$prefix WINEDEBUG=-all "$wine_cmd" msiexec /i "$msi" /qn || die "MSI install failed"
      [[ -f $exe ]] || die "MSI finished but $exe is missing"
      say "Installed Stream Dock into $prefix"
    fi
    install -Dm755 "$component_dir/omarchy-stream-dock" "$bin_dst" || die "cannot install $bin_dst"
    install -Dm644 "$component_dir/omarchy-stream-dock.desktop" "$desktop_dst" || die "cannot install $desktop_dst"
    if same "$rule_src" "$rule_dst"; then
      say "udev rule already installed"
    else
      $sudo_cmd install -Dm644 "$rule_src" "$rule_dst" || die "cannot install $rule_dst"
      $sudo_cmd udevadm control --reload && $sudo_cmd udevadm trigger --subsystem-match=hidraw && udevadm settle
      say "Installed $rule_dst"
    fi
    check_component
    ;;
  uninstall)
    rm -f -- "$bin_dst" "$desktop_dst"
    if [[ -e $rule_dst ]]; then
      $sudo_cmd rm -f -- "$rule_dst" || die "cannot remove $rule_dst"
      $sudo_cmd udevadm control --reload
    fi
    say "Removed the launcher, menu entry and udev rule; the Wine prefix stays in $prefix"
    ;;
  dry-run)
    say "Install the Windows Stream Dock app from $msi into the Wine prefix $prefix"
    say "Install $bin_dst and the 'Stream Dock' menu entry"
    say "Install udev rule $rule_dst so the user can open Stream Dock devices (USB 5548:*)"
    ;;
  check) check_component ;;
  *) die "unknown action '$action' (install|check|dry-run|uninstall)" ;;
esac
