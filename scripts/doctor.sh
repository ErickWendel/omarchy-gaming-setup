#!/usr/bin/env bash
# Non-mutating report for every component. Exits with the number of failed
# components (0 when everything passes).
set -uo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
config_file="$repo_dir/config/machine.env"
[[ -f "$config_file" ]] || config_file="$repo_dir/config/machine.example.env"
# shellcheck source=../config/machine.example.env
set -a; source "$config_file"; set +a
# shellcheck source=lib/machine.sh
source "$repo_dir/scripts/lib/machine.sh"

failed=()
ok() { printf 'OK   %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }

# Run a component check; its own lines explain each failed invariant.
component() {
  local name=$1; shift
  printf '\n== %s\n' "$name"
  if ! module_enabled "$name"; then printf 'INFO skipped on this machine (config/machine.json)\n'; return 0; fi
  if "$@"; then ok "$name checks passed"; else warn "$name needs attention"; failed+=("$name"); fi
}

hyprland_check() {
  local status=0 hypr="$HOME/.config/hypr" wrapper="$HOME/.local/bin/omarchy-match-resolution"
  if cmp -s "$repo_dir/components/hypr/gaming.lua" "$hypr/gaming.lua" &&
     grep -Fxq 'require("hypr.gaming")' "$hypr/hyprland.lua" 2>/dev/null; then
    ok "Hyprland: game window rules installed"
  else
    warn "Hyprland: game window rules missing or outdated: $hypr/gaming.lua"; status=1
  fi
  if cmp -s "$repo_dir/components/hypr/displays.lua" "$hypr/displays.lua" &&
     grep -Fxq 'require("hypr.displays")' "$hypr/hyprland.lua" 2>/dev/null; then
    ok "Hyprland: monitor layout installed (DisplayPort monitor first)"
  else
    warn "Hyprland: monitor layout missing or outdated: $hypr/displays.lua"; status=1
  fi
  if [[ -x $wrapper ]] && cmp -s "$repo_dir/components/steam/match-resolution" "$wrapper"; then
    ok "Steam: resolution wrapper installed ($wrapper)"
  else
    warn "Steam: resolution wrapper missing or outdated: $wrapper"; status=1
  fi
  if "$repo_dir/components/steam/repair-proton-owner" --check; then
    ok "Steam: every Proton build belongs to this account"
  else
    warn "Steam: games on these Protons will not start; run components/steam/repair-proton-owner"; status=1
  fi
  return "$status"
}

desktop_entries_check() {
  local entry invalid=0
  command -v desktop-file-validate >/dev/null 2>&1 || { warn "desktop-file-validate is missing"; return 1; }
  while IFS= read -r -d '' entry; do
    desktop-file-validate "$entry" >/dev/null 2>&1 || { warn "invalid desktop entry: $entry"; invalid=$((invalid + 1)); }
  done < <(find "$HOME/.local/share/applications" -maxdepth 1 -type f -name '*.desktop' -print0 2>/dev/null)
  ((invalid == 0)) && ok "user desktop entries validate"
  ((invalid == 0))
}

printf 'Configuration: %s (%s, role %s)\n' "$config_file" "$machine_json" "$(machine_role)"
command -v omarchy >/dev/null 2>&1 && ok "Omarchy command is available" || { warn "Omarchy command is missing"; failed+=(Omarchy); }

component Packages "$repo_dir/scripts/packages.sh" check
component OpenRGB "$repo_dir/scripts/openrgb.sh" check
component Delta "$repo_dir/scripts/delta.sh" check
component "G29 wheel" "$repo_dir/components/g29/g29.sh" check
component "G923 wheel" "$repo_dir/components/g923/g923.sh" check
component Handbrake "$repo_dir/components/handbrake/handbrake.sh" check
component Keyboard "$repo_dir/components/keyboard/keyboard.sh" check
component "Keyboard wake" "$repo_dir/components/keyboard-wake/keyboard-wake.sh" check
component "Lid hibernate" "$repo_dir/components/lid-hibernate/lid-hibernate.sh" check
component "Battery saver" "$repo_dir/components/battery-saver/battery-saver.sh" check
component "Games disk sharing" "$repo_dir/components/nas/nas.sh" check
component "Elgato Prompter" "$repo_dir/components/prompter/prompter.sh" check
component "Hyprland and Steam" hyprland_check
component "Login apps" "$repo_dir/components/login-apps/login-apps.sh" check
component "Emulator menu entries" "$repo_dir/components/emulators/emulators.sh" check
component "Session restore" "$repo_dir/components/last-session/last-session.sh" check
component "Stream Dock" "$repo_dir/components/stream-dock/stream-dock.sh" check
component "Elgato Key Lights" "$repo_dir/components/elgato-mk2/elgato-mk2.sh" check
component "LG air conditioner" "$repo_dir/components/thinq-ac/thinq-ac.sh" check
component "Steam helper" "$repo_dir/components/steam/helper.sh" check
component "Steam guest account" "$repo_dir/components/steam-guest/steam-guest.sh" check
component PCSX2 "$repo_dir/components/pcsx2/check.sh"
component "Assetto Corsa" "$repo_dir/components/assetto-corsa/assetto-corsa.sh" check
component "Quest VR" "$repo_dir/components/quest-vr/quest-vr.sh" check
component "Forza Horizon 5" "$repo_dir/components/forza-horizon-5/forza-horizon-5.sh" check
component "NFS Underground 2" "$repo_dir/components/nfsu2/nfsu2.sh" check
component "NFS Most Wanted" "$repo_dir/components/nfsmw/nfsmw.sh" check
component "F1 2020" "$repo_dir/components/f1-2020/f1-2020.sh" check
component "GTA VI" "$repo_dir/components/gta6/gta6.sh" check
component "PCSX2 with DLSS 5" "$repo_dir/components/pcsx2-dlss5/pcsx2-dlss5.sh" check
component YARG "$repo_dir/components/yarg/install.sh" check
component "YARG instruments" "$repo_dir/components/yarg/install-instruments.sh" check
component Storage "$repo_dir/scripts/storage.sh" check
component "Desktop entries" desktop_entries_check

printf '\n'
if ((${#failed[@]})); then
  printf 'Components that need attention: %s\n' "$(printf '%s, ' "${failed[@]}" | sed 's/, $//')"
  exit "${#failed[@]}"
fi
echo "All components passed."
