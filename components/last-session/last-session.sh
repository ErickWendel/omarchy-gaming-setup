#!/usr/bin/env bash
# Session restore after a reboot: the omarchy-last-session shell plugin,
# pinned to a reviewed commit. install|check|dry-run.
#
# The plugin runs unsandboxed inside omarchy-shell, so it is checked out at
# the commit below rather than following its main branch. To move to a newer
# release, review the diff and update the pin.
set -uo pipefail

repo_url=https://github.com/asmyshlyaev177/omarchy-last-session.git
# v0.4.7, 2026-12-07. LAST_SESSION_COMMIT only exists for tests.
commit=${LAST_SESSION_COMMIT:-b4f1b0a4a287739369850dd98b0783f4f8365b08}
plugin_id=io.github.asmyshlyaev177.last-session

action=${1:-check}
plugin_dir=${LAST_SESSION_PLUGIN_DIR:-$HOME/.config/omarchy/plugins/$plugin_id}
snapshot=${LAST_SESSION_SNAPSHOT:-${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-last-session/session.json}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR last-session: %s\n' "$*" >&2; exit 1; }

at_pin() { [[ $(git -C "$plugin_dir" rev-parse HEAD 2>/dev/null) == "$commit" ]]; }

enabled() {
  omarchy plugin list --json 2>/dev/null |
    jq -e --arg id "$plugin_id" 'any(.[]; .id == $id and .enabled)' >/dev/null
}

check() {
  local rc=0
  if at_pin; then
    say "OK   last-session: plugin at ${commit:0:7} in $plugin_dir"
  elif [[ -d $plugin_dir/.git ]]; then
    say "FAIL last-session: plugin not at ${commit:0:7} (rerun install to pin it)"; rc=1
  else
    say "FAIL last-session: plugin not installed"; rc=1
  fi
  if enabled; then
    say "OK   last-session: plugin enabled in omarchy-shell"
  else
    say "FAIL last-session: plugin not enabled"; rc=1
  fi
  # The plugin saves on every window change; no snapshot yet only means the
  # shell has not loaded it since install, so it does not fail the check.
  if [[ -s $snapshot ]]; then
    say "OK   last-session: snapshot saved at $snapshot"
  else
    say "INFO last-session: no snapshot yet; it appears after the shell loads the plugin"
  fi
  return "$rc"
}

install() {
  command -v omarchy >/dev/null || die "the omarchy command is missing"
  command -v git >/dev/null || die "git is missing"
  if [[ ! -d $plugin_dir/.git ]]; then
    omarchy plugin add "$repo_url" --yes || die "omarchy plugin add failed"
    [[ -d $plugin_dir/.git ]] || die "plugin was not added at $plugin_dir"
  fi
  if ! at_pin; then
    git -C "$plugin_dir" cat-file -e "$commit^{commit}" 2>/dev/null ||
      git -C "$plugin_dir" fetch -q origin || die "could not fetch $repo_url"
    git -C "$plugin_dir" -c advice.detachedHead=false checkout -q "$commit" ||
      die "could not check out ${commit:0:7} (local changes in $plugin_dir?)"
    say "Pinned the plugin to ${commit:0:7}"
  fi
  if ! enabled; then
    omarchy plugin enable "$plugin_id" || die "omarchy plugin enable failed"
  fi
  check
}

case "$action" in
  check) check ;;
  install) install ;;
  dry-run)
    if at_pin; then say "Plugin already at ${commit:0:7}"
    else say "Add $repo_url to $plugin_dir with omarchy plugin add and pin it to ${commit:0:7}"
    fi
    enabled && say "Plugin already enabled" || say "Enable $plugin_id in omarchy-shell"
    ;;
  *) die "usage: $0 install|check|dry-run" ;;
esac
