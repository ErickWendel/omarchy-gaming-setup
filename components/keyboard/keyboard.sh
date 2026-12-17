#!/usr/bin/env bash
# US International keyboard with Portuguese, Spanish and English accents only:
# install|check|dry-run. No sudo; everything is in the user's home.
#
# install copies keyboard.lua to ~/.config/hypr and requires it from
# hyprland.lua, copies accents.XCompose and includes it at the end of
# ~/.XCompose (so it overrides the locale's table), then reloads Hyprland and
# restarts fcitx5, which reads ~/.XCompose.
set -uo pipefail

component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
action=${1:-check}
home=${KEYBOARD_HOME:-$HOME}
hypr_dir="$home/.config/hypr"
hypr_config="$hypr_dir/hyprland.lua"
require_line='require("hypr.keyboard")'
xcompose="$home/.XCompose"
accents="$home/.config/omarchy-gaming-setup/accents.XCompose"
include_line="include \"$accents\""
backup_root=${OMARCHY_BACKUP_ROOT:-$home/.local/state/omarchy-gaming-setup/backups}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR Keyboard: %s\n' "$*" >&2; exit 1; }

check() {
  local status=0
  if cmp -s "$component_dir/keyboard.lua" "$hypr_dir/keyboard.lua" &&
     grep -Fxq "$require_line" "$hypr_config" 2>/dev/null; then
    say "OK   Keyboard: US International layout installed ($hypr_dir/keyboard.lua)"
  else
    say "FAIL Keyboard: layout missing or outdated: $hypr_dir/keyboard.lua"; status=1
  fi
  if cmp -s "$component_dir/accents.XCompose" "$accents" &&
     [[ $(grep -v '^[[:space:]]*\(#\|$\)' "$xcompose" 2>/dev/null | tail -n1) == "$include_line" ]]; then
    say "OK   Keyboard: PT/ES/EN accent table included last in $xcompose"
  else
    say "FAIL Keyboard: accent table missing, outdated, or not the last include in $xcompose"; status=1
  fi
  return "$status"
}

install_files() {
  [[ -f $hypr_config ]] || die "missing Hyprland config: $hypr_config"
  install -Dm644 "$component_dir/keyboard.lua" "$hypr_dir/keyboard.lua" || die "cannot write $hypr_dir/keyboard.lua"
  if ! grep -Fxq "$require_line" "$hypr_config"; then
    printf '\n-- Keyboard layout managed by omarchy-gaming-setup.\n%s\n' "$require_line" >>"$hypr_config"
    say "Added $require_line to $hypr_config"
  fi

  install -Dm644 "$component_dir/accents.XCompose" "$accents" || die "cannot write $accents"
  # Later definitions win, so the include must stay after the locale's table
  # and Omarchy's include; move it to the end if something was appended since.
  if [[ -f $xcompose && ! -e $backup_root/home/.XCompose ]]; then
    install -Dm644 "$xcompose" "$backup_root/home/.XCompose" && say "Backed up $xcompose"
  fi
  if [[ ! -f $xcompose ]]; then
    printf 'include "%%L"\n' >"$xcompose"
  elif grep -Fxq "$include_line" "$xcompose"; then
    local rest
    rest=$(grep -Fxv -e "$include_line" -e '# PT/ES/EN accents managed by omarchy-gaming-setup.' "$xcompose")
    printf '%s\n' "$rest" >"$xcompose"  # $(...) already dropped trailing blank lines
  fi
  printf '\n# PT/ES/EN accents managed by omarchy-gaming-setup.\n%s\n' "$include_line" >>"$xcompose"
  say "Accent table included from $xcompose"
}

apply() {
  if command -v hyprctl >/dev/null 2>&1 && [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
    hyprctl reload >/dev/null
    local errors
    errors=$(hyprctl configerrors)
    [[ -z $errors ]] || die "Hyprland config errors: $errors"
  fi
  if command -v omarchy-restart-xcompose >/dev/null 2>&1 && pgrep -u "$UID" -x fcitx5 >/dev/null; then
    omarchy-restart-xcompose || die "fcitx5 did not restart; run omarchy-restart-xcompose"
  fi
}

case "$action" in
  check) check ;;
  dry-run)
    say "Install $hypr_dir/keyboard.lua (us, intl) and require it from hyprland.lua"
    say "Install $accents and include it last in $xcompose, then restart fcitx5"
    ;;
  install)
    install_files
    [[ -n ${KEYBOARD_HOME:-} ]] || apply
    check
    ;;
  *) die "usage: keyboard.sh install|check|dry-run" ;;
esac
