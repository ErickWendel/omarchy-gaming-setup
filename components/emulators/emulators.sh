#!/usr/bin/env bash
# Emulator application-menu entries, and saves shared through the games disk
# (saves.py): install|check|dry-run.
set -uo pipefail

component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_dir=$(CDPATH= cd -- "$component_dir/../.." && pwd)
config_file="$repo_dir/config/machine.env"
[[ -f "$config_file" ]] || config_file="$repo_dir/config/machine.example.env"
# shellcheck source=../../config/machine.example.env
source "$config_file"

action=${1:-check}
case $action in
  install|check|dry-run) ;;
  *) printf 'ERROR emulators: unknown action %s (install|check|dry-run)\n' "$action" >&2; exit 2 ;;
esac
status=0
python3 -I "$component_dir/emulators.py" "$action" \
  --uuid "$GAMES_DISK_UUID" --expected-mount "$GAMES_DISK_MOUNT" || status=1
if [[ -d $GAMES_DISK_MOUNT/Emulation/saves ]]; then
  python3 -I "$component_dir/saves.py" "$action" --emulation "$GAMES_DISK_MOUNT/Emulation" || status=1
fi
exit "$status"
