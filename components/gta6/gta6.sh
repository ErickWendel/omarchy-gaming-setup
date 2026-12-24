#!/usr/bin/env bash
# GTA VI through VODKA on this machine: install|check|dry-run.
# The game and VODKA live on the games disk (/wdblack_4TB), which the laptop
# mounts or downloads (components/nas); this installs what each PC needs of its
# own: umu-launcher and the script the Steam shortcut runs. Saves
# (~/.local/share/vodka/data) sync for a downloaded copy; the shader cache
# (~/.cache/vodka) is per GPU and stays.
set -uo pipefail

action=${1:-check}
component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
script=${GTA6_SCRIPT:-$HOME/.local/bin/vodka-gta6}
pkg_add=${GTA6_PKG_ADD:-omarchy-pkg-add}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR gta6: %s\n' "$*" >&2; exit 1; }

case $action in
  install)
    command -v umu-run >/dev/null || "$pkg_add" umu-launcher || die "cannot install umu-launcher"
    if ! cmp -s -- "$component_dir/vodka-gta6" "$script"; then
      [[ ! -e $script ]] || cp -p -- "$script" "$script.before-gta6" || die "cannot back up $script"
      install -Dm755 -- "$component_dir/vodka-gta6" "$script" || die "cannot write $script"
      say "Installed $script"
    fi
    ;;
  check)
    failures=0
    ok() { say "OK   gta6: $*"; }
    fail() { say "FAIL gta6: $*"; failures=$((failures + 1)); }
    cmp -s -- "$component_dir/vodka-gta6" "$script" && ok "launch script installed" || fail "$script missing or outdated"
    command -v umu-run >/dev/null && ok "umu-launcher installed" || fail "umu-launcher missing"
    exit "$failures"
    ;;
  dry-run) say "Install umu-launcher and $script (GTA VI's Steam shortcut runs it)" ;;
  *) die "unknown action '$action' (install|check|dry-run)" ;;
esac
