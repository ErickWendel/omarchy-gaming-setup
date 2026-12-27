#!/usr/bin/env bash
# Steam VR games on a Meta Quest 3 over Wi-Fi: install|check|dry-run.
# WiVRn streams to the headset and xrizer turns the games' OpenVR calls into
# OpenXR, so SteamVR is not needed. install adds the AUR packages, opens
# WiVRn's port to the home network and binds "reset view" to the G923 in both
# Assetto Corsa games. It uses sudo; check and dry-run change nothing.
set -uo pipefail

component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
action=${1:-check}
# shellcheck source=../../scripts/lib/machine.sh
source "$component_dir/../../scripts/lib/machine.sh"

# The lib32 packages serve 32-bit games.
packages=(wivrn-server lib32-wivrn-server wivrn-dashboard xrizer lib32-xrizer)
port=9757
lan=$(machine_get nas.lan 192.168.0.0/24)
sources=("$lan" fe80::/10)
sudo_cmd=${QUEST_VR_SUDO-sudo}
pacman_cmd=${QUEST_VR_PACMAN:-pacman}
aur_add_cmd=${QUEST_VR_AUR_ADD:-omarchy-pkg-aur-add}
ufw_cmd=${QUEST_VR_UFW:-ufw}
ufw_dir=${QUEST_VR_UFW_DIR:-/etc/ufw}
pgrep_cmd=${QUEST_VR_PGREP:-pgrep}
compatdata=${QUEST_VR_STEAM_LIBRARY:-/wdblack_4TB/SteamLibrary}/steamapps/compatdata
documents=pfx/drive_c/users/steamuser/Documents
backup_dir=${QUEST_VR_BACKUP_DIR:-$HOME/.local/state/omarchy-gaming-setup/backups/quest-vr}

say() { printf '%s\n' "$*"; }
warn() { printf 'WARN quest-vr: %s\n' "$*" >&2; }
missing() { local pkg; for pkg in "${packages[@]}"; do "$pacman_cmd" -Q "$pkg" >/dev/null 2>&1 || printf '%s\n' "$pkg"; done; }

game_name() { case $1 in acc) say "Assetto Corsa Competizione" ;; ac) say "Assetto Corsa" ;; esac; }
controls_file() {
  case $1 in
    acc) say "$compatdata/805550/$documents/Assetto Corsa Competizione/Config/controls.json" ;;
    ac) say "$compatdata/244210/$documents/Assetto Corsa/cfg/controls.ini" ;;
  esac
}
game_running() {
  case $1 in
    acc) "$pgrep_cmd" -f 'AC2-Win64-Shipping\.exe' >/dev/null 2>&1 ;;
    ac) "$pgrep_cmd" -f 'assettocorsa[\\/](acs|AssettoCorsa)\.exe' >/dev/null 2>&1 ;;
  esac
}
bind_reset() { local game=$1; shift; python3 -I "$component_dir/bind_reset_view.py" "$game" "$(controls_file "$game")" "$@"; }

# ufw's saved rules are world-readable, so check needs no sudo.
port_open() {
  local source=$1 proto=$2 file=user.rules
  [[ $source == *:* ]] && file=user6.rules
  grep -Eq -- "^-A ufw6?-user-input -p $proto --dport $port -s ${source//./\\.} -j ACCEPT" "$ufw_dir/$file" 2>/dev/null
}

install_packages() {
  local needed
  mapfile -t needed < <(missing)
  ((${#needed[@]})) || { say "WiVRn and xrizer already installed"; return 0; }
  "$aur_add_cmd" "${needed[@]}" || { warn "cannot install ${needed[*]}"; return 1; }
  say "Installed ${needed[*]}"
}

install_firewall() {
  local source proto
  for source in "${sources[@]}"; do
    for proto in tcp udp; do
      port_open "$source" "$proto" && continue
      $sudo_cmd "$ufw_cmd" allow from "$source" to any port "$port" proto "$proto" comment WiVRn >/dev/null ||
        { warn "cannot open $proto $port to $source in ufw"; return 1; }
      say "ufw: $proto $port open to $source"
    done
  done
}

install_reset_view() {
  local game failed=0 status
  for game in acc ac; do
    if [[ ! -f $(controls_file "$game") ]]; then
      say "$(game_name "$game"): no controls file yet; start the game once, then rerun"
      continue
    fi
    bind_reset "$game"; status=$?
    if ((status == 1)) && game_running "$game"; then
      warn "$(game_name "$game") is running and would overwrite its controls; close it and rerun"; failed=1; continue
    fi
    if ((status == 1)); then bind_reset "$game" --write --backup-dir "$backup_dir"; status=$?; fi
    if ((status == 0)); then say "$(game_name "$game"): reset view is on the G923"
    else warn "$(game_name "$game"): reset view not bound"; failed=1; fi
  done
  return "$failed"
}

install_component() {
  local failed=() step
  for step in packages firewall reset_view; do "install_$step" || failed+=("$step"); done
  ((${#failed[@]} == 0)) || { warn "steps that need attention: ${failed[*]}"; return 1; }
}

check_component() {
  local failures=0 pkg source proto game closed=()
  ok() { say "OK   quest-vr: $*"; }
  fail() { say "FAIL quest-vr: $*"; failures=$((failures + 1)); }
  for pkg in "${packages[@]}"; do
    "$pacman_cmd" -Q "$pkg" >/dev/null 2>&1 && ok "$pkg installed" || fail "$pkg not installed"
  done
  for source in "${sources[@]}"; do
    for proto in tcp udp; do port_open "$source" "$proto" || closed+=("$proto from $source"); done
  done
  if ((${#closed[@]})); then fail "port $port closed in ufw: $(printf '%s, ' "${closed[@]}" | sed 's/, $//')"
  else ok "port $port open to the home network"; fi
  for game in acc ac; do
    if [[ ! -f $(controls_file "$game") ]]; then say "INFO quest-vr: $(game_name "$game") has no controls file; skipped"
    elif bind_reset "$game"; then ok "$(game_name "$game"): reset view is on the G923"
    else fail "$(game_name "$game"): reset view is not on the G923"; fi
  done
  return "$failures"
}

case $action in
  install) install_component ;;
  check) check_component ;;
  dry-run)
    say "Install missing AUR packages: ${packages[*]}"
    say "Open TCP and UDP $port in ufw to ${sources[*]}"
    say "Bind reset view to G923 button 9 in Assetto Corsa and Competizione (backups in $backup_dir)"
    ;;
  *) printf 'ERROR quest-vr: unknown action %s (install|check|dry-run)\n' "$action" >&2; exit 2 ;;
esac
