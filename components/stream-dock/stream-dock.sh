#!/usr/bin/env bash
# MiraBox Stream Dock under Wine: install|check|dry-run|uninstall.
# install runs the Windows MSI into its own Wine prefix, turns off Wine's tray
# stand-in window, and puts the erickwendel.stream-dock widget on the bar (the
# macOS app's menu bar item), and starts Stream Dock hidden at login through the
# stream-dock.service user unit; it uses sudo for the udev rule. check and dry-run change nothing. uninstall keeps the prefix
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
ctl_dst=${STREAM_DOCK_CTL_DST:-$HOME/.local/bin/omarchy-stream-dock-ctl}
plugin_id=erickwendel.stream-dock
plugin_src="$component_dir/$plugin_id"
plugin_dst=${STREAM_DOCK_PLUGIN_DST:-$HOME/.config/omarchy/plugins/$plugin_id}
omarchy_cmd=${STREAM_DOCK_OMARCHY:-omarchy}
shell_cmd=${STREAM_DOCK_SHELL:-omarchy-shell}
unit=stream-dock.service
unit_dst=${STREAM_DOCK_UNIT_DST:-$HOME/.config/systemd/user/$unit}
systemctl_cmd=${STREAM_DOCK_SYSTEMCTL:-systemctl}
sudo_cmd=${STREAM_DOCK_SUDO-sudo}
wine_cmd=${STREAM_DOCK_WINE:-wine}
sysfs=${STREAM_DOCK_SYSFS:-/sys}
dev=${STREAM_DOCK_DEV:-/dev}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR stream-dock: %s\n' "$*" >&2; exit 1; }
same() { [[ -r $2 ]] && cmp -s "$1" "$2"; }
same_dir() { [[ -d $2 ]] && diff -rq "$1" "$2" >/dev/null 2>&1; }
plugin_enabled() {
  "$omarchy_cmd" plugin list --json 2>/dev/null |
    jq -e --arg id "$plugin_id" 'any(.[]; .id == $id and .enabled)' >/dev/null
}
# With no X11 tray on the desktop, Wine draws the app's tray icon in a small
# window of its own; the bar widget replaces it.
systray_off() {
  awk '/^\[Software\\\\Wine\\\\Explorer\]/ { s = 1; next } /^\[/ { s = 0 }
    s && /^"ShowSystray"=dword:00000000$/ { found = 1 } END { exit !found }' "$prefix/user.reg" 2>/dev/null
}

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
  if systray_off; then say "OK   stream-dock: Wine tray window turned off"
  else say "FAIL stream-dock: Wine tray window still on in $prefix"; failures=1; fi
  if same "$component_dir/omarchy-stream-dock-ctl" "$ctl_dst" && same_dir "$plugin_src" "$plugin_dst"; then
    say "OK   stream-dock: bar widget installed"
  else say "FAIL stream-dock: bar widget or omarchy-stream-dock-ctl missing or outdated"; failures=1; fi
  if plugin_enabled; then say "OK   stream-dock: bar widget enabled"
  else say "FAIL stream-dock: bar widget $plugin_id not enabled"; failures=1; fi
  if same "$component_dir/$unit" "$unit_dst" && "$systemctl_cmd" --user is-enabled --quiet "$unit"; then
    say "OK   stream-dock: starts hidden at login ($unit enabled)"
  else say "FAIL stream-dock: $unit missing, outdated or not enabled"; failures=1; fi
  for node in $(docks); do
    found=1
    if [[ -r $dev/$node && -w $dev/$node ]]; then say "OK   stream-dock: device $dev/$node is accessible"
    else say "FAIL stream-dock: device $dev/$node is not accessible (replug it after installing the rule)"; failures=1; fi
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
    install -Dm755 "$component_dir/omarchy-stream-dock-ctl" "$ctl_dst" || die "cannot install $ctl_dst"
    if systray_off; then
      say "Wine tray window already off"
    else
      WINEPREFIX=$prefix WINEDEBUG=-all "$wine_cmd" reg add 'HKCU\Software\Wine\Explorer' /v ShowSystray /t REG_DWORD /d 0 /f >/dev/null ||
        die "cannot turn off the Wine tray window"
      say "Turned off the Wine tray window (applies from the next Stream Dock start)"
    fi
    if same_dir "$plugin_src" "$plugin_dst"; then
      say "Stream Dock bar widget already installed"
    else
      # Only this plugin's own folder is replaced, and only after the path checks out.
      [[ ${plugin_dst##*/} == "$plugin_id" ]] || die "unexpected plugin folder: $plugin_dst"
      mkdir -p -- "$plugin_dst" && cp -r -- "$plugin_src/." "$plugin_dst/" || die "cannot install $plugin_dst"
      say "Installed the Stream Dock bar widget in $plugin_dst"
    fi
    if plugin_enabled; then
      say "Stream Dock bar widget already enabled"
    else
      # A new plugin folder is unknown to the running shell until it rescans.
      "$shell_cmd" shell rescanPlugins >/dev/null 2>&1 || say "omarchy-shell is not running; the widget appears at the next login"
      "$omarchy_cmd" plugin enable "$plugin_id" right || die "cannot enable $plugin_id"
      say "Put the Stream Dock bar widget on the bar (right)"
    fi
    if same "$component_dir/$unit" "$unit_dst" && "$systemctl_cmd" --user is-enabled --quiet "$unit"; then
      say "$unit already installed and enabled"
    else
      install -Dm644 "$component_dir/$unit" "$unit_dst" || die "cannot install $unit_dst"
      "$systemctl_cmd" --user daemon-reload
      # enable, not enable --now: the app may already be open in this session.
      "$systemctl_cmd" --user enable "$unit" >/dev/null 2>&1 || die "cannot enable $unit"
      say "Enabled $unit: Stream Dock starts hidden at the next login"
    fi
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
    "$systemctl_cmd" --user disable "$unit" >/dev/null 2>&1
    rm -f -- "$unit_dst"; "$systemctl_cmd" --user daemon-reload
    "$omarchy_cmd" plugin disable "$plugin_id" >/dev/null 2>&1
    [[ ${plugin_dst##*/} == "$plugin_id" && -d $plugin_dst ]] && rm -rf -- "$plugin_dst"
    rm -f -- "$bin_dst" "$desktop_dst" "$ctl_dst"
    if [[ -e $rule_dst ]]; then
      $sudo_cmd rm -f -- "$rule_dst" || die "cannot remove $rule_dst"
      $sudo_cmd udevadm control --reload
    fi
    say "Removed the login start, bar widget, launcher, menu entry and udev rule; the Wine prefix stays in $prefix"
    ;;
  dry-run)
    say "Install the Windows Stream Dock app from $msi into the Wine prefix $prefix"
    say "Install $bin_dst and the 'Stream Dock' menu entry"
    say "Turn off Wine's tray window in the prefix (ShowSystray=0)"
    say "Install $ctl_dst and the $plugin_id bar widget in $plugin_dst, and put it on the bar"
    say "Install and enable $unit_dst: Stream Dock starts hidden at login"
    say "Install udev rule $rule_dst so the user can open Stream Dock devices (USB 5548:*)"
    ;;
  check) check_component ;;
  *) die "unknown action '$action' (install|check|dry-run|uninstall)" ;;
esac
