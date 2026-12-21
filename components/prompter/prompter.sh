#!/usr/bin/env bash
# Elgato Prompter as a monitor: install|check|dry-run.
# The Prompter (USB 17e9:ff1a) is a DisplayLink USB display. Linux needs the
# evdi kernel module and Synaptics' DisplayLink Manager service to drive it;
# with both, Hyprland lists it as a monitor (DVI-I-<n>, 1024x600). QPrompt, the
# teleprompter app shown on it, comes from Flathub for this user: the AUR build
# (2.0.3) fails to load against Arch's Qt 6.12, and the Flatpak brings its own Qt.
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
monitors_cmd=${PROMPTER_MONITORS:-hyprctl monitors}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR prompter: %s\n' "$*" >&2; exit 1; }
missing() { local pkg; for pkg in "${aur_packages[@]}"; do "$pacman_cmd" -Q "$pkg" >/dev/null 2>&1 || printf '%s\n' "$pkg"; done; }
plugged_in() { "$lsusb_cmd" -d "$usb_id" >/dev/null 2>&1; }
# shellcheck disable=SC2086 # monitors_cmd is a command with arguments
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
    ;;
  *) die "unknown action '$action' (install|check|dry-run)" ;;
esac
