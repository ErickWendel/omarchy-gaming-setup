#!/usr/bin/env bash
# Elgato Prompter as a monitor: install|check|dry-run.
# The Prompter (USB 17e9:ff1a) is a DisplayLink USB display. Linux needs the
# evdi kernel module and Synaptics' DisplayLink Manager service to drive it;
# with both, Hyprland lists it as a monitor (DVI-I-<n>, 1024x600). QPrompt, the
# teleprompter app shown on it, comes from Flathub for this user: the AUR build
# (2.0.3) fails to load against Arch's Qt 6.12, and the Flatpak brings its own Qt.
# The erickwendel.prompter bar widget turns the Prompter's screen off and on
# through omarchy-prompter-screen, which disables its Hyprland output;
# prompter.lua keeps it off at login until then.
# install uses sudo (through omarchy-pkg-aur-add); check and dry-run change nothing.
set -uo pipefail

action=${1:-check}
aur_packages=(evdi-dkms displaylink)
flatpak_app=com.cuperino.qprompt
service=displaylink.service
usb_id=17e9:ff1a
sudo_cmd=${PROMPTER_SUDO-sudo}
systemctl_cmd=${PROMPTER_SYSTEMCTL:-systemctl}
pacman_cmd=${PROMPTER_PACMAN:-pacman}
aur_add_cmd=${PROMPTER_AUR_ADD:-omarchy-pkg-aur-add}
lsusb_cmd=${PROMPTER_LSUSB:-lsusb}
flatpak_cmd=${PROMPTER_FLATPAK:-flatpak}
omarchy_cmd=${PROMPTER_OMARCHY:-omarchy}
shell_cmd=${PROMPTER_SHELL:-omarchy-shell}
component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
helper_src="$component_dir/omarchy-prompter-screen"
helper_dst=${PROMPTER_HELPER_DST:-$HOME/.local/bin/omarchy-prompter-screen}
plugin_id=erickwendel.prompter
plugin_src="$component_dir/$plugin_id"
plugin_dst=${PROMPTER_PLUGIN_DST:-$HOME/.config/omarchy/plugins/$plugin_id}
hypr_dir=${PROMPTER_HYPR_DIR:-$HOME/.config/hypr}
hyprctl_cmd=${PROMPTER_HYPRCTL:-hyprctl}
rule_src="$component_dir/prompter.lua"
rule_dst="$hypr_dir/prompter.lua"
rule_require='require("hypr.prompter")'
monitors_cmd=${PROMPTER_MONITORS:-hyprctl monitors all}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR prompter: %s\n' "$*" >&2; exit 1; }
missing() { local pkg; for pkg in "${aur_packages[@]}"; do "$pacman_cmd" -Q "$pkg" >/dev/null 2>&1 || printf '%s\n' "$pkg"; done; }
plugged_in() { "$lsusb_cmd" -d "$usb_id" >/dev/null 2>&1; }
# shellcheck disable=SC2086 # monitors_cmd is a command with arguments
same() { [[ -r $2 ]] && cmp -s "$1" "$2"; }
same_dir() { [[ -d $2 ]] && diff -rq "$1" "$2" >/dev/null 2>&1; }
plugin_enabled() {
  "$omarchy_cmd" plugin list --json 2>/dev/null |
    jq -e --arg id "$plugin_id" 'any(.[]; .id == $id and .enabled)' >/dev/null
}
has_rule() { same "$rule_src" "$rule_dst" && grep -Fxq "$rule_require" "$hypr_dir/hyprland.lua" 2>/dev/null; }
has_app() { "$flatpak_cmd" info --user "$flatpak_app" >/dev/null 2>&1; }
is_monitor() { $monitors_cmd 2>/dev/null | grep -q 'Elgato Prom'; }

install_component() {
  local needed
  mapfile -t needed < <(missing)
  if ((${#needed[@]})); then
    "$aur_add_cmd" "${needed[@]}" || die "cannot install ${needed[*]}"
    say "Installed ${needed[*]}"
  else
    say "DisplayLink driver already installed"
  fi
  if "$systemctl_cmd" is-enabled --quiet "$service" && "$systemctl_cmd" is-active --quiet "$service"; then
    say "$service already enabled and running"
  else
    $sudo_cmd "$systemctl_cmd" enable --now "$service" || die "cannot enable $service"
    say "Enabled $service"
  fi
  if has_app; then
    say "QPrompt already installed"
  else
    "$flatpak_cmd" install --user -y --noninteractive flathub "$flatpak_app" || die "cannot install $flatpak_app"
    say "Installed QPrompt ($flatpak_app)"
  fi
  if same "$helper_src" "$helper_dst"; then
    say "omarchy-prompter-screen already installed"
  else
    install -Dm755 "$helper_src" "$helper_dst" || die "cannot install $helper_dst"
    say "Installed $helper_dst"
  fi
  if has_rule; then
    say "Prompter screen already set to start off"
  else
    local errors
    [[ -f $hypr_dir/hyprland.lua ]] || die "missing Hyprland config: $hypr_dir/hyprland.lua"
    install -Dm644 "$rule_src" "$rule_dst" || die "cannot install $rule_dst"
    if ! grep -Fxq "$rule_require" "$hypr_dir/hyprland.lua"; then
      printf '\n-- Elgato Prompter screen off at login, managed by omarchy-gaming-setup.\n-- Keep it after hypr.displays.\n%s\n' "$rule_require" >>"$hypr_dir/hyprland.lua" ||
        die "cannot edit $hypr_dir/hyprland.lua"
    fi
    if [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
      "$hyprctl_cmd" reload >/dev/null
      errors=$("$hyprctl_cmd" configerrors)
      [[ -z $errors ]] || die "Hyprland config errors: $errors"
    fi
    say "The Prompter's screen starts off ($rule_dst)"
  fi
  if same_dir "$plugin_src" "$plugin_dst"; then
    say "Prompter bar widget already installed"
  else
    # Only this plugin's own folder is replaced, and only after the path checks out.
    [[ ${plugin_dst##*/} == "$plugin_id" ]] || die "unexpected plugin folder: $plugin_dst"
    mkdir -p -- "$plugin_dst" && cp -r -- "$plugin_src/." "$plugin_dst/" || die "cannot install $plugin_dst"
    say "Installed the Prompter bar widget in $plugin_dst"
  fi
  if plugin_enabled; then
    say "Prompter bar widget already enabled"
  else
    # A new plugin folder is unknown to the running shell until it rescans.
    "$shell_cmd" shell rescanPlugins >/dev/null 2>&1 || say "omarchy-shell is not running; the widget appears at the next login"
    "$omarchy_cmd" plugin enable "$plugin_id" right || die "cannot enable $plugin_id"
    say "Put the Prompter bar widget on the bar (right)"
  fi
}

check_component() {
  local failures=0 pkg
  ok() { say "OK   prompter: $*"; }
  fail() { say "FAIL prompter: $*"; failures=$((failures + 1)); }
  for pkg in "${aur_packages[@]}"; do
    "$pacman_cmd" -Q "$pkg" >/dev/null 2>&1 && ok "$pkg installed" || fail "$pkg not installed"
  done
  "$systemctl_cmd" is-enabled --quiet "$service" && ok "$service enabled" || fail "$service not enabled"
  has_app && ok "QPrompt installed ($flatpak_app)" || fail "QPrompt not installed ($flatpak_app)"
  same "$helper_src" "$helper_dst" && ok "omarchy-prompter-screen installed" || fail "omarchy-prompter-screen missing or outdated: $helper_dst"
  has_rule && ok "screen starts off at login" || fail "screen-off rule missing or outdated: $rule_dst"
  same_dir "$plugin_src" "$plugin_dst" && ok "bar widget installed" || fail "bar widget missing or outdated: $plugin_dst"
  plugin_enabled && ok "bar widget enabled" || fail "bar widget $plugin_id not enabled"
  if plugged_in; then
    is_monitor && ok "Prompter is a Hyprland monitor" \
      || fail "Prompter is plugged in but not a monitor (systemctl status $service)"
  else
    say "INFO prompter: Prompter not plugged in; monitor not checked"
  fi
  return "$failures"
}

case $action in
  install) install_component ;;
  check) check_component ;;
  dry-run)
    say "Install missing AUR packages: ${aur_packages[*]} (evdi kernel module through DKMS)"
    say "Enable and start $service"
    say "Install QPrompt from Flathub for this user: $flatpak_app"
    say "Install $rule_dst and require it from hyprland.lua, so the screen starts off"
    say "Install $helper_dst and the $plugin_id bar widget in $plugin_dst, and put it on the bar"
    ;;
  *) die "unknown action '$action' (install|check|dry-run)" ;;
esac
