#!/usr/bin/env bash
# Login apps: machine.json decides per app; false retires it with a backup,
# true only reports, unset changes nothing, and dry-run/check never write.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
script="$repo_dir/components/login-apps/login-apps.sh"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$root/home/.config/autostart"
cat >"$root/systemctl" <<STUB
#!/usr/bin/env bash
case \$2 in
  is-enabled) [[ -e "$root/sunshine-on" ]] ;;
  disable) rm "$root/sunshine-on"; echo "\$*" >>"$root/calls" ;;
esac
STUB
chmod +x "$root/systemctl"
export HOME="$root/home" LOGIN_APPS_SYSTEMCTL="$root/systemctl" machine_json="$root/machine.json"
export OMARCHY_BACKUP_ROOT="$root/backups"
entry="$HOME/.config/autostart/steam.desktop"
echo "Exec=steam" >"$entry"; touch "$root/sunshine-on"

echo '{}' >"$machine_json"
"$script" install >/dev/null && "$script" check >/dev/null || fail "unset apps are not left alone"
[[ -e $entry && -e $root/sunshine-on ]] || fail "install changed unset apps"

echo '{"login": {"steam": false, "sunshine": false}}' >"$machine_json"
"$script" dry-run >/dev/null || fail "dry-run failed"
"$script" check >/dev/null && fail "check passed while both start at login"
[[ -e $entry && -e $root/sunshine-on ]] || fail "dry-run or check changed something"
"$script" install >/dev/null || fail "install failed"
[[ ! -e $entry && ! -e $root/sunshine-on ]] || fail "install left an app in login"
[[ $(cat "$root/backups/.config/autostart/steam.desktop") == "Exec=steam" ]] || fail "Steam's entry was not backed up"
"$script" check >/dev/null || fail "check failed after install"
"$script" install >/dev/null || fail "second install failed"
[[ $(wc -l <"$root/calls") -eq 1 ]] || fail "second install disabled Sunshine again"

echo '{"login": {"steam": true}}' >"$machine_json"
"$script" check >/dev/null && fail "check passed with a wanted app missing"
"$script" install >/dev/null || fail "install failed for a wanted app"
[[ ! -e $entry ]] || fail "install created Steam's entry"
echo '{"login": {"steam": "no"}}' >"$machine_json"
"$script" install >/dev/null 2>&1 && fail "accepted an invalid value"
echo "login apps tests passed"
