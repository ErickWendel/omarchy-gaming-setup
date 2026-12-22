#!/usr/bin/env bash
# LG air conditioner bar widget: install|check|dry-run.
# Installs omarchy-thinq (talks to LG's ThinQ Connect cloud API) and the
# erickwendel.thinq-ac bar widget, and puts the widget on the bar. Linking the
# LG account is a separate, interactive step: omarchy-thinq setup.
# Nothing here needs sudo; check and dry-run change nothing.
set -uo pipefail

action=${1:-check}
omarchy_cmd=${THINQ_OMARCHY:-omarchy}
shell_cmd=${THINQ_SHELL:-omarchy-shell}
component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
helper_src="$component_dir/omarchy-thinq"
helper_dst=${THINQ_HELPER_DST:-$HOME/.local/bin/omarchy-thinq}
plugin_id=erickwendel.thinq-ac
plugin_src="$component_dir/$plugin_id"
plugin_dst=${THINQ_PLUGIN_DST:-$HOME/.config/omarchy/plugins/$plugin_id}
config_file=${THINQ_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/omarchy-thinq/config.json}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR thinq-ac: %s\n' "$*" >&2; exit 1; }
same() { [[ -r $2 ]] && cmp -s "$1" "$2"; }
same_dir() { [[ -d $2 ]] && diff -rq "$1" "$2" >/dev/null 2>&1; }
plugin_enabled() {
  "$omarchy_cmd" plugin list --json 2>/dev/null |
    jq -e --arg id "$plugin_id" 'any(.[]; .id == $id and .enabled)' >/dev/null
}

install_component() {
  if same "$helper_src" "$helper_dst"; then
    say "omarchy-thinq already installed"
  else
    install -Dm755 "$helper_src" "$helper_dst" || die "cannot install $helper_dst"
    say "Installed $helper_dst"
  fi
  if same_dir "$plugin_src" "$plugin_dst"; then
    say "LG air conditioner bar widget already installed"
  else
    # Only this plugin's own folder is written, and only after the path checks out.
    [[ ${plugin_dst##*/} == "$plugin_id" ]] || die "unexpected plugin folder: $plugin_dst"
    mkdir -p -- "$plugin_dst" && cp -r -- "$plugin_src/." "$plugin_dst/" || die "cannot install $plugin_dst"
    say "Installed the LG air conditioner bar widget in $plugin_dst"
  fi
  if plugin_enabled; then
    say "LG air conditioner bar widget already enabled"
  else
    # A new plugin folder is unknown to the running shell until it rescans.
    "$shell_cmd" shell rescanPlugins >/dev/null 2>&1 || say "omarchy-shell is not running; the widget appears at the next login"
    "$omarchy_cmd" plugin enable "$plugin_id" right || die "cannot enable $plugin_id"
    say "Put the LG air conditioner bar widget on the bar (right)"
  fi
  [[ -r $config_file ]] || say "Next: link the LG account with: omarchy-thinq setup (or the widget's Set up button)"
}

check_component() {
  local failures=0
  ok() { say "OK   thinq-ac: $*"; }
  fail() { say "FAIL thinq-ac: $*"; failures=$((failures + 1)); }
  same "$helper_src" "$helper_dst" && ok "omarchy-thinq installed" || fail "omarchy-thinq missing or outdated: $helper_dst"
  same_dir "$plugin_src" "$plugin_dst" && ok "bar widget installed" || fail "bar widget missing or outdated: $plugin_dst"
  plugin_enabled && ok "bar widget enabled" || fail "bar widget $plugin_id not enabled"
  if [[ -r $config_file ]]; then
    ok "LG account linked ($config_file)"
  else
    say "INFO thinq-ac: LG account not linked yet; run omarchy-thinq setup"
  fi
  return "$failures"
}

case $action in
  install) install_component ;;
  check) check_component ;;
  dry-run)
    say "Install $helper_dst and the $plugin_id bar widget in $plugin_dst, and put it on the bar"
    [[ -r $config_file ]] || say "Then link the LG account with: omarchy-thinq setup (interactive)"
    ;;
  *) die "unknown action '$action' (install|check|dry-run)" ;;
esac
