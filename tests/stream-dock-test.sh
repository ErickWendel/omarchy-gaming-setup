#!/usr/bin/env bash
# Stream Dock component: install runs the MSI once into the prefix, installs the
# launcher, menu entry and udev rule, finds the dock by its hidraw HID_ID, and
# uninstall keeps the prefix.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
script="$repo_dir/components/stream-dock/stream-dock.sh"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Fake wine: msiexec "installs" StreamDock.exe and counts its runs.
cat >"$root/wine" <<'W'
#!/usr/bin/env bash
if [[ $1 == msiexec ]]; then
  echo run >>"$WINEPREFIX/msi-runs"
  mkdir -p "$WINEPREFIX/drive_c/Program Files (x86)/StreamDock"
  : >"$WINEPREFIX/drive_c/Program Files (x86)/StreamDock/StreamDock.exe"
fi
W
chmod +x "$root/wine"
printf '#!/bin/sh\n' >"$root/udevadm"; chmod +x "$root/udevadm"; export PATH="$root:$PATH"
: >"$root/installer.msi"
mkdir -p "$root/sys/class/hidraw/hidraw9/device"
echo 'HID_ID=0003:00005548:00006670' >"$root/sys/class/hidraw/hidraw9/device/uevent"

export STREAM_DOCK_MSI="$root/installer.msi" STREAM_DOCK_PREFIX="$root/prefix" \
  STREAM_DOCK_RULE_DST="$root/rules/71-omarchy-stream-dock.rules" \
  STREAM_DOCK_BIN_DST="$root/bin/omarchy-stream-dock" \
  STREAM_DOCK_DESKTOP_DST="$root/apps/omarchy-stream-dock.desktop" \
  STREAM_DOCK_SUDO=true STREAM_DOCK_WINE="$root/wine" STREAM_DOCK_SYSFS="$root/sys"

"$script" check >/dev/null && fail "check passed before install"
"$script" dry-run >/dev/null
# STREAM_DOCK_SUDO=true makes the rule copy a no-op; install it as the user.
STREAM_DOCK_SUDO= "$script" install >"$root/out" || true
grep -q 'Installed Stream Dock' "$root/out" || fail "MSI was not run"
grep -q 'hidraw9' "$root/out" || fail "dock not detected"
[[ -x $STREAM_DOCK_BIN_DST && -f $STREAM_DOCK_DESKTOP_DST && -f $STREAM_DOCK_RULE_DST ]] || fail "files not installed"
STREAM_DOCK_SUDO= "$script" install >/dev/null || true
[[ $(wc -l <"$root/prefix/msi-runs") == 1 ]] || fail "MSI ran again on reinstall"
STREAM_DOCK_SUDO= "$script" uninstall >/dev/null
[[ ! -e $STREAM_DOCK_BIN_DST && ! -e $STREAM_DOCK_RULE_DST && -d $root/prefix ]] || fail "uninstall wrong"
echo "stream-dock tests passed"
