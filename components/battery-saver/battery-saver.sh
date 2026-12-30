#!/usr/bin/env bash
# Battery saver: install|check|dry-run|uninstall. No sudo.
# Installs, on a machine with a battery:
#   - the battery-saver user service: laptop panel at 60 Hz and brightness
#     capped at 50% on battery, both restored on external power;
#   - ~/.config/hypr/battery-saver.lua, required once from hyprland.lua, which
#     keeps the 60 Hz mode across config reloads;
#   - ~/.config/uwsm/env.d/40-omarchy-gaming-igpu-only, which starts Hyprland on
#     the laptop panel's GPU alone when no external monitor is connected at
#     login, so the NVIDIA GPU can power off (applies at the next login).
# On a machine without a battery every action reports that and changes nothing.
set -uo pipefail

component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
action=${1:-check}
config_home=${XDG_CONFIG_HOME:-$HOME/.config}
hypr_dir=${BATTERY_SAVER_HYPR_DIR:-$config_home/hypr}
env_dir=${BATTERY_SAVER_ENV_DIR:-$config_home/uwsm/env.d}
lib_dir=${BATTERY_SAVER_LIB_DIR:-$HOME/.local/lib/omarchy-gaming-setup}
unit_dir=${BATTERY_SAVER_UNIT_DIR:-$config_home/systemd/user}
systemctl_cmd=${BATTERY_SAVER_SYSTEMCTL:-systemctl}
battery_present_cmd=${BATTERY_SAVER_BATTERY_PRESENT:-omarchy-battery-present}
hyprctl_cmd=${BATTERY_SAVER_HYPRCTL:-hyprctl}

unit=battery-saver.service
env_name=40-omarchy-gaming-igpu-only
require_line='require("hypr.battery-saver")'
config=$hypr_dir/hyprland.lua
# source:destination:mode
files=(
  "battery-saver:$lib_dir/battery-saver:755"
  "battery-saver.lua:$hypr_dir/battery-saver.lua:644"
  "$unit:$unit_dir/$unit:644"
  "$env_name:$env_dir/$env_name:644"
)

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR battery-saver: %s\n' "$*" >&2; exit 1; }
same() { [[ -r $2 ]] && cmp -s "$1" "$2"; }
has_battery() { "$battery_present_cmd" >/dev/null 2>&1; }
in_hyprland() { command -v "$hyprctl_cmd" >/dev/null 2>&1 && [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; }

install_component() {
  has_battery || { say "No battery: nothing to install"; return 0; }
  [[ -f $config ]] || die "missing Hyprland config: $config"
  local entry src dst mode
  for entry in "${files[@]}"; do
    IFS=: read -r src dst mode <<<"$entry"
    same "$component_dir/$src" "$dst" && continue
    install -Dm"$mode" "$component_dir/$src" "$dst" || die "cannot install $dst"
    say "Installed $dst"
  done
  if ! grep -Fxq "$require_line" "$config"; then
    printf '\n-- Laptop panel at 60 Hz on battery, managed by omarchy-gaming-setup.\n%s\n' "$require_line" >>"$config"
    say "Added $require_line to $config"
  fi
  if in_hyprland; then
    "$hyprctl_cmd" reload >/dev/null
    local errors
    errors=$("$hyprctl_cmd" configerrors)
    [[ -z $errors || $errors == "no errors" ]] || die "Hyprland config errors: $errors"
  fi
  "$systemctl_cmd" --user daemon-reload
  "$systemctl_cmd" --user enable "$unit" >/dev/null 2>&1 || die "cannot enable $unit"
  "$systemctl_cmd" --user restart "$unit" || die "cannot start $unit"
  say "Battery saver running ($unit); the NVIDIA GPU powers off from the next login without an external monitor"
}

check_component() {
  local failures=0 entry src dst mode
  ok() { say "OK   battery-saver: $*"; }
  fail() { say "FAIL battery-saver: $*"; failures=$((failures + 1)); }
  if ! has_battery; then
    ok "no battery, nothing to check"
    return 0
  fi
  for entry in "${files[@]}"; do
    IFS=: read -r src dst mode <<<"$entry"
    same "$component_dir/$src" "$dst" && ok "$dst installed" || fail "$dst missing or outdated"
  done
  grep -Fxq "$require_line" "$config" 2>/dev/null && ok "hyprland.lua requires battery-saver.lua" \
    || fail "$config does not require battery-saver.lua"
  "$systemctl_cmd" --user is-active --quiet "$unit" && ok "$unit running" || fail "$unit not running"
  return "$failures"
}

uninstall_component() {
  "$systemctl_cmd" --user disable --now "$unit" >/dev/null 2>&1 || true
  local entry src dst mode
  for entry in "${files[@]}"; do
    IFS=: read -r src dst mode <<<"$entry"
    [[ -e $dst ]] || continue
    rm -f -- "$dst" && say "Removed $dst"
  done
  if [[ -f $config ]] && grep -Fxq "$require_line" "$config"; then
    sed -i -e '/^-- Laptop panel at 60 Hz on battery, managed by omarchy-gaming-setup\.$/d' \
      -e "/^require(\"hypr\.battery-saver\")$/d" "$config"
    say "Removed $require_line from $config"
  fi
  rm -f -- "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-gaming-setup/battery-saver-mode"
  in_hyprland && "$hyprctl_cmd" reload >/dev/null
  say "The NVIDIA GPU stays awake again from the next login"
}

case $action in
  install) install_component ;;
  check) check_component ;;
  uninstall) uninstall_component ;;
  dry-run)
    if has_battery; then
      for entry in "${files[@]}"; do
        IFS=: read -r src dst mode <<<"$entry"
        same "$component_dir/$src" "$dst" || say "Install $dst"
      done
      grep -Fxq "$require_line" "$config" 2>/dev/null || say "Add $require_line to $config"
      say "Enable and start $unit"
    else
      say "No battery: nothing to install"
    fi
    ;;
  *) die "unknown action '$action' (install|check|dry-run|uninstall)" ;;
esac
