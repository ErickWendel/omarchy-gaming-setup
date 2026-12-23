#!/usr/bin/env bash
# Which apps may start at login on this machine: install|check|dry-run.
# config/machine.json lists them under "login": false keeps an app out of
# login, true expects it there, and an app not listed is left alone.
#   steam     Steam's own ~/.config/autostart/steam.desktop
#   sunshine  Sunshine's user service, enabled by its package
# install never stops a running app, and never turns one on: true only makes
# check report an app that is missing from login.
set -uo pipefail

action=${1:-check}
repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
systemctl_cmd=${LOGIN_APPS_SYSTEMCTL:-systemctl}
steam_entry="$HOME/.config/autostart/steam.desktop"
sunshine_unit=app-dev.lizardbyte.app.Sunshine.service

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR login apps: %s\n' "$*" >&2; exit 1; }
# shellcheck source=../../scripts/lib/common.sh
source "$repo_dir/scripts/lib/common.sh"
# shellcheck source=../../scripts/lib/machine.sh
source "$repo_dir/scripts/lib/machine.sh"

starts_at_login() {
  case $1 in
    steam) [[ -e $steam_entry || -L $steam_entry ]] ;;
    sunshine) "$systemctl_cmd" --user is-enabled --quiet "$sunshine_unit" 2>/dev/null ;;
  esac
}

keep_out() {
  case $1 in
    steam) retire_autostart_entry "$steam_entry" ;;
    sunshine)
      "$systemctl_cmd" --user disable "$sunshine_unit" >/dev/null 2>&1 || die "cannot disable $sunshine_unit"
      say "Disabled $sunshine_unit"
      ;;
  esac
}

case $action in install|check|dry-run) ;; *) die "unknown action '$action' (install|check|dry-run)" ;; esac

failures=0
for app in steam sunshine; do
  wanted=$(machine_get "login.$app")
  case $wanted in
    ""|true|false) ;;
    *) die "login.$app must be true or false in $machine_json, not '$wanted'" ;;
  esac
  if [[ -z $wanted ]]; then
    say "INFO login apps: $app is not set in machine.json; left alone"
  elif [[ $wanted == false ]] && starts_at_login "$app"; then
    case $action in
      install) keep_out "$app" ;;
      dry-run) say "Stop $app from starting at login" ;;
      check) say "FAIL login apps: $app starts at login"; failures=$((failures + 1)) ;;
    esac
  elif [[ $wanted == true ]] && ! starts_at_login "$app"; then
    case $app in
      steam) hint="enable Steam > Settings > Interface > Run Steam when my computer starts" ;;
      sunshine) hint="run systemctl --user enable $sunshine_unit" ;;
    esac
    say "FAIL login apps: $app does not start at login; $hint"
    [[ $action == check ]] && failures=$((failures + 1))
  else
    [[ $wanted == true ]] && say "OK   login apps: $app starts at login" || say "OK   login apps: $app does not start at login"
  fi
done
exit "$failures"
