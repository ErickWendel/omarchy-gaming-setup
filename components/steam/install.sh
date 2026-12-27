#!/usr/bin/env bash
set -euo pipefail

# Whether Steam starts at login is its own "Run Steam when my computer starts"
# setting (~/.config/autostart/steam.desktop), managed by
# components/login-apps. Remove an extra Hyprland launch, so that setting is
# the only startup path.
autostart="$HOME/.config/hypr/autostart.lua"

if [[ -f $autostart ]] && grep -Eq '^[[:space:]]*o\.launch_on_start\("steam( [^"]*)?"\)' "$autostart"; then
  sed -Ei '/^[[:space:]]*o\.launch_on_start\("steam( [^"]*)?"\)/d' "$autostart"
  echo "Removed the duplicate Steam launch from $autostart"
  if command -v hyprctl >/dev/null 2>&1 && [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
    hyprctl reload >/dev/null
    errors=$(hyprctl configerrors)
    [[ -z $errors ]] || { echo "Hyprland config errors: $errors" >&2; exit 1; }
  fi
else
  echo "Hyprland autostart has no duplicate Steam launch."
fi

# Match Proton games' saved resolution to the current monitor (ultrawide or
# 4K TV) before each launch; a mismatched exclusive-fullscreen mode makes
# Proton cover the game with an empty black window.
component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
wrapper="$HOME/.local/bin/omarchy-match-resolution"
install -Dm755 "$component_dir/match-resolution" "$wrapper"

mapfile -t localconfigs < <(find "${STEAM_ROOT:-$HOME/.local/share/Steam}/userdata" \
  -mindepth 3 -maxdepth 3 -path "*/userdata/${STEAM_USER_ID:-*}/config/localconfig.vdf" -type f -print 2>/dev/null)
if ((${#localconfigs[@]} != 1)); then
  echo "Expected one Steam user localconfig.vdf, found ${#localconfigs[@]} (set STEAM_USER_ID to pick one); set launch options manually:" >&2
  echo "  $wrapper %command%" >&2
elif pgrep -x steam >/dev/null 2>&1; then
  echo "Steam is running; exit it and rerun this script to set launch options."
else
  python "$component_dir/configure_launch_options.py" \
    --localconfig "${localconfigs[0]}" --wrapper "$wrapper"
fi

# The Steam guest shares this install. A Proton it updated cannot start games
# here until its files belong to this account again: check now and at login.
install -Dm755 "$component_dir/repair-proton-owner" "$HOME/.local/lib/omarchy-gaming-setup/repair-proton-owner"
install -Dm644 "$component_dir/repair-proton-owner.service" "$HOME/.config/systemd/user/repair-proton-owner.service"
systemctl --user daemon-reload
systemctl --user enable repair-proton-owner.service >/dev/null 2>&1
"$component_dir/repair-proton-owner" || echo "Some Proton builds were not repaired (see above); rerun this script later." >&2

# Pin Mortal Kombat 1, Forza Horizon 5 and Cyberpunk 2077 to stable Proton 11. On Proton
# Experimental every weekly update can make Steam re-download and replay
# their whole Vulkan shader cache.
if pgrep -x steam >/dev/null 2>&1; then
  echo "Steam is running; exit it and rerun this script to pin MK1, FH5 and Cyberpunk to Proton 11."
else
  python3 -I "$component_dir/pin_proton.py" \
    --config "${STEAM_ROOT:-$HOME/.local/share/Steam}/config/config.vdf" \
    --backup-dir "${STEAM_BACKUP_DIR:-$HOME/.local/state/omarchy-gaming-setup/backups}"
fi
