#!/usr/bin/env bash
# Quest VR component: install adds only missing packages, opens the port once,
# and leaves a running game's controls alone; dry-run changes nothing.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
script="$repo_dir/components/quest-vr/quest-vr.sh"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$root/bin" "$root/ufw"
cat >"$root/bin/pacman" <<STUB
#!/usr/bin/env bash
[[ \$1 == -Q ]] && grep -qx "\$2" "$root/installed" 2>/dev/null
STUB
cat >"$root/bin/aur-add" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$@" | tee -a "$root/aur-calls" >>"$root/installed"
STUB
# ufw allow from SRC to any port PORT proto PROTO comment WiVRn
cat >"$root/bin/ufw" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"$root/ufw-calls"
file=user.rules chain=ufw-user-input; [[ \$3 == *:* ]] && file=user6.rules chain=ufw6-user-input
echo "-A \$chain -p \$9 --dport \$7 -s \$3 -j ACCEPT" >>"$root/ufw/\$file"
STUB
cat >"$root/bin/pgrep" <<STUB
#!/usr/bin/env bash
[[ -e "$root/running" ]]
STUB
chmod +x "$root"/bin/*
echo '{"nas":{"lan":"10.1.2.0/24"}}' >"$root/machine.json"
export machine_json="$root/machine.json" QUEST_VR_SUDO= QUEST_VR_PACMAN="$root/bin/pacman" \
  QUEST_VR_AUR_ADD="$root/bin/aur-add" QUEST_VR_UFW="$root/bin/ufw" QUEST_VR_UFW_DIR="$root/ufw" \
  QUEST_VR_PGREP="$root/bin/pgrep" QUEST_VR_STEAM_LIBRARY="$root/library" QUEST_VR_BACKUP_DIR="$root/backups"

"$script" check >/dev/null && fail "check passed before install"
"$script" dry-run >/dev/null
[[ ! -e $root/installed && ! -e $root/ufw-calls ]] || fail "dry-run changed something"

printf '%s\n' wivrn-server xrizer >"$root/installed"
"$script" install >/dev/null || fail "install without the games failed"
[[ $(paste -sd' ' "$root/aur-calls") == "lib32-wivrn-server wivrn-dashboard lib32-xrizer" ]] || fail "wrong packages installed"
[[ $(wc -l <"$root/ufw-calls") -eq 4 ]] || fail "expected four ufw rules"
grep -q 'from 10.1.2.0/24 .* proto udp' "$root/ufw-calls" || fail "port not limited to the configured network"
"$script" check >/dev/null || fail "check failed after install"

controls="$root/library/steamapps/compatdata/244210/pfx/drive_c/users/steamuser/Documents/Assetto Corsa/cfg/controls.ini"
mkdir -p "${controls%/*}"
printf '[CONTROLLERS]\r\nCON0=Logitech G923\r\n[__CM_RESET_CAMERA_VR]\r\nJOY=-1\r\nBUTTON=-1\r\n' >"$controls"
touch "$root/running"
"$script" install >/dev/null 2>&1 && fail "install passed with the game running"
grep -q '^BUTTON=-1' "$controls" || fail "changed a running game's controls"
"$script" check >/dev/null && fail "check passed without the binding"
rm "$root/running"
"$script" install >/dev/null || fail "install with the game closed failed"
grep -q '^BUTTON=9' "$controls" || fail "reset view not bound"
"$script" check >/dev/null || fail "check failed with everything in place"
[[ $(wc -l <"$root/ufw-calls") -eq 4 && $(wc -l <"$root/aur-calls") -eq 3 ]] || fail "reinstall repeated work"
echo "quest-vr tests passed"
