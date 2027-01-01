#!/usr/bin/env bash
# Battery saver: the watcher picks 60 Hz and caps brightness on battery and
# undoes both on external power; the UWSM env file starts Hyprland on the
# panel's GPU only when no external monitor is connected and an NVIDIA GPU is.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
dir="$repo_dir/components/battery-saver"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# --- watcher -----------------------------------------------------------------
mkdir -p "$root/ps/ADP1" "$root/ps/BAT1" "$root/bin"
echo Mains >"$root/ps/ADP1/type"
echo Battery >"$root/ps/BAT1/type"
plug() { echo "$1" >"$root/ps/ADP1/online"; }
log="$root/calls"
echo 65535 >"$root/level"
cat >"$root/bin/hyprctl" <<EOF
#!/bin/bash
echo "hyprctl \$*" >>"$log"
[[ \$1 == -j ]] && cat <<'JSON'
[{"name":"eDP-2","width":2560,"height":1600,"refreshRate":240.00101,
  "availableModes":["2560x1600@240.00Hz","2560x1600@60.00Hz","1920x1200@240.00Hz","1920x1200@48.00Hz"]},
 {"name":"DP-1","width":1920,"height":1080,"refreshRate":60,"availableModes":["1920x1080@30.00Hz"]}]
JSON
exit 0
EOF
cat >"$root/bin/brightnessctl" <<EOF
#!/bin/bash
echo "brightnessctl \$*" >>"$log"
case "\$*" in
  *"set 50%") echo 32767 >"$root/level" ;;
  *set*) echo "\${@: -1}" >"$root/level" ;;
  *-m) echo "amdgpu_bl2,backlight,\$(<"$root/level"),x%,65535" ;;
esac
EOF
chmod +x "$root/bin/"*
export BATTERY_SAVER_POWER_SUPPLY="$root/ps" BATTERY_SAVER_STATE_DIR="$root/state"
export BATTERY_SAVER_HYPRCTL="$root/bin/hyprctl" BATTERY_SAVER_BRIGHTNESSCTL="$root/bin/brightnessctl"
# msi-ec and the MSI Control helper (run without sudo here).
ec="$root/msi-ec"; mkdir -p "$ec"; echo turbo >"$ec/shift_mode"; echo auto >"$ec/fan_mode"
cat >"$root/bin/msi-ec-control" <<EOF
#!/bin/bash
echo "helper \$*" >>"$log"
case \$2 in performance) s=turbo f=auto ;; balanced) s=comfort f=auto ;; silent) s=comfort f=silent ;; battery) s=eco f=auto ;; esac
echo \$s >"$ec/shift_mode"; echo \$f >"$ec/fan_mode"
EOF
chmod +x "$root/bin/msi-ec-control"
export BATTERY_SAVER_MSI_EC="$ec" BATTERY_SAVER_MSI_HELPER="$root/bin/msi-ec-control" BATTERY_SAVER_SUDO=
watcher="$dir/battery-saver"
mode_file="$root/state/battery-saver-mode"

plug 1
"$watcher" apply >/dev/null
[[ ! -e $mode_file ]] || fail "mode written on external power"
grep -q reload "$log" 2>/dev/null && fail "reloaded on external power with nothing to undo"

plug 0
"$watcher" apply >/dev/null
[[ $(<"$mode_file") == "eDP-2 2560x1600@60.00" ]] || fail "wrong battery mode: $(cat "$mode_file")"
grep -Fxq "hyprctl reload" "$log" || fail "Hyprland not reloaded on battery"
[[ $(<"$root/level") == 32767 ]] || fail "brightness not capped"
[[ $(<"$ec/shift_mode") == eco ]] || fail "MSI profile not switched to Battery"

# The user raises the brightness on battery: a second apply leaves it, and
# back on external power it is not overwritten.
echo 60000 >"$root/level"
"$watcher" apply >/dev/null
[[ $(<"$root/level") == 60000 ]] || fail "brightness lowered twice in one unplug"
: >"$log"
plug 1
"$watcher" apply >/dev/null
[[ ! -e $mode_file ]] || fail "mode kept on external power"
grep -Fxq "hyprctl reload" "$log" || fail "Hyprland not reloaded on external power"
[[ $(<"$root/level") == 60000 ]] || fail "brightness the user set on battery was overwritten"
[[ $(<"$ec/shift_mode") == turbo ]] || fail "Performance not restored on external power"

# A profile picked on battery is kept on external power.
plug 0; "$watcher" apply >/dev/null
"$root/bin/msi-ec-control" profile silent
plug 1; "$watcher" apply >/dev/null
[[ $(<"$ec/fan_mode") == silent ]] || fail "profile picked on battery was overwritten"
"$root/bin/msi-ec-control" profile performance

# Untouched on battery: the brightness comes back.
plug 0; "$watcher" apply >/dev/null
plug 1; "$watcher" apply >/dev/null
[[ $(<"$root/level") == 60000 ]] || fail "brightness not restored: $(cat "$root/level")"

# Already dim: left alone.
echo 10000 >"$root/level"
plug 0; "$watcher" apply >/dev/null
[[ $(<"$root/level") == 10000 ]] || fail "dim brightness raised"
plug 1; "$watcher" apply >/dev/null

# --- UWSM env file -------------------------------------------------------------
# connector-status... card-driver...
make_drm() {
  rm -rf "$root/drm"; mkdir -p "$root/drm" "$root/drivers/nvidia" "$root/drivers/amdgpu"
  local card=$1 driver=$2; shift 2
  mkdir -p "$root/drm/$card/device"
  ln -s "$root/drivers/$driver" "$root/drm/$card/device/driver"
  while (($#)); do
    if [[ $1 == card*-* ]]; then
      mkdir -p "$root/drm/$1"; echo "$2" >"$root/drm/$1/status"; shift 2
    else
      mkdir -p "$root/drm/$1/device"; ln -s "$root/drivers/$2" "$root/drm/$1/device/driver"; shift 2
    fi
  done
}
env_value() { env -u AQ_DRM_DEVICES -u __EGL_VENDOR_LIBRARY_FILENAMES OMARCHY_GAMING_DRM_PATH="$root/drm" sh -c ". '$dir/40-omarchy-gaming-igpu-only'; echo \"\${AQ_DRM_DEVICES:-}\"; set | grep -c '^omarchy_gaming_' || true; echo \"\${__EGL_VENDOR_LIBRARY_FILENAMES:-}\""; }

make_drm card2 amdgpu card1 nvidia card2-eDP-2 connected card1-HDMI-A-1 disconnected card2-DP-3 disconnected
out=$(env_value)
[[ $(sed -n 1p <<<"$out") == /dev/dri/card2 ]] || fail "panel-only login did not pick card2: $out"
[[ $(sed -n 2p <<<"$out") == 0 ]] || fail "env file leaked its variables"
if [[ -r /usr/share/glvnd/egl_vendor.d/50_mesa.json ]]; then
  [[ $(sed -n 3p <<<"$out") == */50_mesa.json ]] || fail "Hyprland not limited to Mesa's EGL"
fi

make_drm card2 amdgpu card1 nvidia card2-eDP-2 connected card1-HDMI-A-1 connected
out=$(env_value)
[[ -z $(sed -n 1p <<<"$out") ]] || fail "set with an HDMI monitor connected"
[[ -z $(sed -n 3p <<<"$out") ]] || fail "EGL limited with an HDMI monitor connected"

make_drm card2 amdgpu card1 nvidia card2-eDP-2 connected card2-DP-3 connected
[[ -z $(env_value | sed -n 1p) ]] || fail "set with a USB-C monitor connected"

make_drm card1 nvidia card1-DP-1 connected
[[ -z $(env_value | sed -n 1p) ]] || fail "set on a desktop with no laptop panel"

make_drm card1 amdgpu card0 amdgpu card1-eDP-1 connected
[[ -z $(env_value | sed -n 1p) ]] || fail "set without an NVIDIA GPU"

# --- installer -------------------------------------------------------------------
home="$root/home"; mkdir -p "$home/.config/hypr"
echo '-- config' >"$home/.config/hypr/hyprland.lua"
cat >"$root/bin/systemctl" <<EOF
#!/bin/bash
echo "systemctl \$*" >>"$log"
[[ \$2 == is-active ]] && grep -q "enable" "$log"
exit 0
EOF
printf '#!/bin/bash\nexit 0\n' >"$root/bin/present"
printf '#!/bin/bash\nexit 1\n' >"$root/bin/absent"
chmod +x "$root/bin/"*
run_installer() {
  HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_STATE_HOME="$home/.local/state" HYPRLAND_INSTANCE_SIGNATURE= \
    BATTERY_SAVER_SYSTEMCTL="$root/bin/systemctl" BATTERY_SAVER_BATTERY_PRESENT="$root/bin/$1" "$dir/battery-saver.sh" "$2"
}
: >"$log"
run_installer absent install | grep -q "No battery" || fail "installed without a battery"
[[ ! -e $home/.config/hypr/battery-saver.lua ]] || fail "files installed without a battery"
run_installer absent check >/dev/null || fail "check failed without a battery"

run_installer present check >/dev/null && fail "check passed before install"
run_installer present install >/dev/null || fail "install failed"
for f in .config/hypr/battery-saver.lua .config/uwsm/env.d/40-omarchy-gaming-igpu-only \
  .config/systemd/user/battery-saver.service .local/lib/omarchy-gaming-setup/battery-saver; do
  [[ -e $home/$f ]] || fail "$f not installed"
done
run_installer present install >/dev/null
[[ $(grep -c 'require("hypr.battery-saver")' "$home/.config/hypr/hyprland.lua") == 1 ]] || fail "require line added twice"
run_installer present check >/dev/null || fail "check failed after install"
run_installer present uninstall >/dev/null
grep -q battery-saver "$home/.config/hypr/hyprland.lua" && fail "require line left after uninstall"
[[ ! -e $home/.config/uwsm/env.d/40-omarchy-gaming-igpu-only ]] || fail "env file left after uninstall"

echo "battery-saver tests passed"
