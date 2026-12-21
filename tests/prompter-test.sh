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
  PROMPTER_SYSTEMCTL="$root/bin/systemctl" PROMPTER_LSUSB="$root/bin/lsusb" PROMPTER_FLATPAK="$root/bin/flatpak" PROMPTER_MONITORS="$root/bin/monitors"

"$script" check >/dev/null && fail "check passed before install"
"$script" dry-run >/dev/null
[[ ! -e $root/installed && ! -e $root/enabled && ! -e $root/app ]] || fail "dry-run changed something"

echo evdi-dkms >"$root/installed"
"$script" install >/dev/null || fail "install failed"
[[ $(cat "$root/aur-calls") == displaylink ]] || fail "install did not add only the missing package"
[[ -e $root/enabled ]] || fail "install did not enable the service"
[[ -e $root/app ]] || fail "install did not install QPrompt"
"$script" check >/dev/null || fail "check failed after install (unplugged)"
touch "$root/plugged"
"$script" check >/dev/null || fail "check failed with the Prompter as a monitor"
rm "$root/enabled"
"$script" check >/dev/null && fail "check passed with the service off"
"$script" install >/dev/null || fail "second install failed"
[[ $(wc -l <"$root/aur-calls") -eq 1 && $(wc -l <"$root/flatpak-calls") -eq 1 ]] ||
  fail "second install reinstalled packages"
echo "prompter tests passed"
