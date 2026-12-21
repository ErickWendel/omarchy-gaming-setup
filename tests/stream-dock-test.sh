#!/usr/bin/env bash
# Stream Dock component: install runs the MSI once into the prefix, installs the
# launcher, menu entry, udev rule, bar widget and its helper, turns off Wine's
# tray window, finds the dock by its hidraw HID_ID, and uninstall keeps the
# prefix.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
script="$repo_dir/components/stream-dock/stream-dock.sh"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Fake wine: msiexec "installs" StreamDock.exe and counts its runs; reg add
# writes the tray setting the way Wine stores it.
cat >"$root/wine" <<'W'
#!/usr/bin/env bash
if [[ $1 == reg ]]; then
  printf '[Software\\\\Wine\\\\Explorer] 1\n"ShowSystray"=dword:00000000\n' >>"$WINEPREFIX/user.reg"
elif [[ $1 == msiexec ]]; then
  echo run >>"$WINEPREFIX/msi-runs"
  mkdir -p "$WINEPREFIX/drive_c/Program Files (x86)/StreamDock"
  : >"$WINEPREFIX/drive_c/Program Files (x86)/StreamDock/StreamDock.exe"
fi
W
chmod +x "$root/wine"
cat >"$root/omarchy" <<O
#!/usr/bin/env bash
case "\$1 \$2" in
  "plugin list") if [[ -e "$root/plugin-on" ]]; then echo '[{"id":"erickwendel.stream-dock","enabled":true}]'; else echo '[]'; fi ;;
  "plugin enable") touch "$root/plugin-on" ;;
  "plugin disable") rm -f "$root/plugin-on" ;;
esac
O
chmod +x "$root/omarchy"
cat >"$root/systemctl" <<S
#!/usr/bin/env bash
case "\$2" in
  is-enabled) [[ -e "$root/unit-on" ]] ;;
  enable) touch "$root/unit-on" ;;
  disable) rm -f "$root/unit-on" ;;
esac
S
chmod +x "$root/systemctl"
printf '#!/bin/sh\n' >"$root/udevadm"; chmod +x "$root/udevadm"; export PATH="$root:$PATH"
: >"$root/installer.msi"
mkdir -p "$root/sys/class/hidraw/hidraw9/device"
echo 'HID_ID=0003:00005548:00006670' >"$root/sys/class/hidraw/hidraw9/device/uevent"
mkdir -p "$root/dev"; : >"$root/dev/hidraw9"

export STREAM_DOCK_MSI="$root/installer.msi" STREAM_DOCK_PREFIX="$root/prefix" \
  STREAM_DOCK_RULE_DST="$root/rules/71-omarchy-stream-dock.rules" \
  STREAM_DOCK_BIN_DST="$root/bin/omarchy-stream-dock" \
  STREAM_DOCK_DESKTOP_DST="$root/apps/omarchy-stream-dock.desktop" \
  STREAM_DOCK_SUDO=true STREAM_DOCK_WINE="$root/wine" STREAM_DOCK_SYSFS="$root/sys" STREAM_DOCK_DEV="$root/dev" \
  STREAM_DOCK_CTL_DST="$root/bin/omarchy-stream-dock-ctl" \
  STREAM_DOCK_PLUGIN_DST="$root/plugins/erickwendel.stream-dock" \
  STREAM_DOCK_OMARCHY="$root/omarchy" STREAM_DOCK_SHELL=true \
  STREAM_DOCK_SYSTEMCTL="$root/systemctl" STREAM_DOCK_UNIT_DST="$root/units/stream-dock.service"

"$script" check >/dev/null && fail "check passed before install"
"$script" dry-run >/dev/null
# STREAM_DOCK_SUDO=true makes the rule copy a no-op; install it as the user.
STREAM_DOCK_SUDO= "$script" install >"$root/out" || fail "install failed: $(cat "$root/out")"
grep -q 'FAIL' "$root/out" && fail "check failed after install: $(cat "$root/out")"
grep -q 'Installed Stream Dock' "$root/out" || fail "MSI was not run"
grep -q 'hidraw9' "$root/out" || fail "dock not detected"
[[ -x $STREAM_DOCK_BIN_DST && -f $STREAM_DOCK_DESKTOP_DST && -f $STREAM_DOCK_RULE_DST ]] || fail "files not installed"
[[ -x $STREAM_DOCK_CTL_DST && -f $STREAM_DOCK_PLUGIN_DST/BarWidget.qml && -e $root/plugin-on ]] || fail "bar widget not installed"
[[ -f $STREAM_DOCK_UNIT_DST && -e $root/unit-on ]] || fail "login service not installed and enabled"
STREAM_DOCK_SUDO= "$script" install >/dev/null || fail "reinstall failed"
[[ $(wc -l <"$root/prefix/msi-runs") == 1 ]] || fail "MSI ran again on reinstall"
[[ $(grep -c ShowSystray "$root/prefix/user.reg") == 1 ]] || fail "tray setting written twice"
STREAM_DOCK_SUDO= "$script" uninstall >/dev/null
[[ ! -e $STREAM_DOCK_BIN_DST && ! -e $STREAM_DOCK_RULE_DST && -d $root/prefix ]] || fail "uninstall wrong"
[[ ! -e $STREAM_DOCK_CTL_DST && ! -e $STREAM_DOCK_PLUGIN_DST && ! -e $root/plugin-on ]] || fail "bar widget left after uninstall"
[[ ! -e $STREAM_DOCK_UNIT_DST && ! -e $root/unit-on ]] || fail "login service left after uninstall"

# omarchy-stream-dock-ctl status: no window and no process means stopped and
# hidden; the dock is found by its HID_ID.
ctl="$repo_dir/components/stream-dock/omarchy-stream-dock-ctl"
printf '#!/bin/sh\necho "[]"\n' >"$root/hyprctl"; chmod +x "$root/hyprctl"
status=$(STREAM_DOCK_HYPRCTL="$root/hyprctl" STREAM_DOCK_CLASS=no-such-class.exe "$ctl" status)
echo "$status" | jq -e '.hidden == true and .connected == true' >/dev/null || fail "ctl status wrong: $status"
echo "stream-dock tests passed"
