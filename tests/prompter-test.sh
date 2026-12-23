#!/usr/bin/env bash
# Prompter component: install adds only missing packages and enables the
# DisplayLink service and installs QPrompt once; check reports packages, the
# service, QPrompt and the monitor.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
script="$repo_dir/components/prompter/prompter.sh"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Fake tools keep their state in files under $root.
mkdir -p "$root/bin"
cat >"$root/bin/pacman" <<STUB
#!/usr/bin/env bash
[[ \$1 == -Q ]] && grep -qx "\$2" "$root/installed" 2>/dev/null
STUB
cat >"$root/bin/aur-add" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$@" >>"$root/installed"; printf '%s\n' "\$@" >>"$root/aur-calls"
STUB
cat >"$root/bin/systemctl" <<STUB
#!/usr/bin/env bash
case \$1 in
  is-enabled|is-active) [[ -e "$root/enabled" ]] ;;
  enable) touch "$root/enabled" ;;
esac
STUB
cat >"$root/bin/flatpak" <<STUB
#!/usr/bin/env bash
case \$1 in
  info) [[ -e "$root/app" ]] ;;
  install) touch "$root/app"; echo x >>"$root/flatpak-calls" ;;
esac
STUB
cat >"$root/bin/omarchy" <<STUB
#!/usr/bin/env bash
case "\$1 \$2" in
  "plugin list") if [[ -e "$root/plugin-on" ]]; then echo '[{"id":"erickwendel.prompter","enabled":true}]'; else echo '[]'; fi ;;
  "plugin enable") touch "$root/plugin-on"; echo "\$3 \$4" >>"$root/enable-calls" ;;
esac
STUB
cat >"$root/bin/lsusb" <<STUB
#!/usr/bin/env bash
[[ -e "$root/plugged" ]]
STUB
cat >"$root/bin/monitors" <<STUB
#!/usr/bin/env bash
[[ -e "$root/enabled" ]] && echo "	description: IDI Elgato Prom. 0x01348D27"
true
STUB
chmod +x "$root"/bin/*
export PROMPTER_SUDO= PROMPTER_PACMAN="$root/bin/pacman" PROMPTER_AUR_ADD="$root/bin/aur-add" \
  PROMPTER_SYSTEMCTL="$root/bin/systemctl" PROMPTER_LSUSB="$root/bin/lsusb" PROMPTER_FLATPAK="$root/bin/flatpak" \
  PROMPTER_OMARCHY="$root/bin/omarchy" PROMPTER_SHELL=true PROMPTER_HELPER_DST="$root/home/bin/omarchy-prompter-screen" \
  PROMPTER_PLUGIN_DST="$root/home/plugins/erickwendel.prompter" PROMPTER_MONITORS="$root/bin/monitors" \
  PROMPTER_HYPR_DIR="$root/hypr" PROMPTER_HYPRCTL=true
mkdir "$root/hypr"; echo 'require("hypr.displays")' >"$root/hypr/hyprland.lua"

"$script" check >/dev/null && fail "check passed before install"
"$script" dry-run >/dev/null
[[ ! -e $root/installed && ! -e $root/enabled && ! -e $root/app && ! -e $root/home && ! -e $root/hypr/prompter.lua ]] || fail "dry-run changed something"

echo evdi-dkms >"$root/installed"
"$script" install >/dev/null || fail "install failed"
[[ $(cat "$root/aur-calls") == displaylink ]] || fail "install did not add only the missing package"
[[ -e $root/enabled ]] || fail "install did not enable the service"
[[ -e $root/app ]] || fail "install did not install QPrompt"
[[ -x $PROMPTER_HELPER_DST ]] || fail "install did not install omarchy-prompter-screen"
[[ -f $root/hypr/prompter.lua && $(tail -n1 "$root/hypr/hyprland.lua") == 'require("hypr.prompter")' ]] ||
  fail "install did not load prompter.lua last"
[[ -f $PROMPTER_PLUGIN_DST/BarWidget.qml && -f $PROMPTER_PLUGIN_DST/i18n/en.json ]] || fail "install did not install the bar widget"
[[ $(cat "$root/enable-calls") == "erickwendel.prompter right" ]] || fail "install did not enable the bar widget"
"$script" check >/dev/null || fail "check failed after install (unplugged)"
touch "$root/plugged"
"$script" check >/dev/null || fail "check failed with the Prompter as a monitor"
rm "$root/enabled"
"$script" check >/dev/null && fail "check passed with the service off"
"$script" install >/dev/null || fail "second install failed"
[[ $(wc -l <"$root/aur-calls") -eq 1 && $(wc -l <"$root/flatpak-calls") -eq 1 ]] ||
  fail "second install reinstalled packages"
[[ $(grep -c hypr.prompter "$root/hypr/hyprland.lua") -eq 1 ]] || fail "second install required prompter.lua twice"
[[ $(wc -l <"$root/enable-calls") -eq 1 ]] || fail "second install enabled the widget again"

# omarchy-prompter-screen against a fake hyprctl that keeps the output state.
helper="$repo_dir/components/prompter/omarchy-prompter-screen"
cat >"$root/bin/hyprctl" <<STUB
#!/usr/bin/env bash
if [[ \$1 == monitors ]]; then
  [[ -e "$root/no-prompter" ]] && { echo '[{"name":"DP-1","description":"LG","disabled":false}]'; exit; }
  d=false; [[ -e "$root/out-off" ]] && d=true
  echo '[{"name":"DP-1","description":"LG","disabled":false},{"name":"DVI-I-1","description":"IDI Elgato Prom. 0x01","disabled":'\$d'}]'
elif [[ \$1 == dispatch ]]; then
  echo "\$2" >>"$root/dispatches"
  if [[ \$2 == *"disabled = true"* ]]; then touch "$root/out-off"; else rm -f "$root/out-off"; fi
fi
STUB
chmod +x "$root/bin/hyprctl"
export PROMPTER_HYPRCTL="$root/bin/hyprctl"
[[ $("$helper" status) == on ]] || fail "status not on"
"$helper" toggle && [[ $("$helper" status) == off ]] || fail "toggle did not turn it off"
grep -q 'output = "DVI-I-1", disabled = true' "$root/dispatches" || fail "off did not disable DVI-I-1"
"$helper" off && [[ $(wc -l <"$root/dispatches") -eq 1 ]] || fail "off when already off dispatched again"
"$helper" on && [[ $("$helper" status) == on ]] || fail "on did not turn it back on"
grep -q 'disabled = false, mode = "preferred"' "$root/dispatches" || fail "on did not give the output a mode"
touch "$root/no-prompter"
[[ $("$helper" status) == absent ]] || fail "status not absent without the Prompter"
"$helper" toggle 2>/dev/null && fail "toggle succeeded without the Prompter"
echo "prompter tests passed"
