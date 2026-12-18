#!/usr/bin/env bash
# Hibernate when the lid closes on battery: install|check|dry-run|uninstall.
# install uses sudo. It sets hibernation up with Omarchy's own
# omarchy-hibernation-setup (swapfile, resume= boot option, resume hook), enables
# the NVIDIA hibernate services, and installs the logind lid setting once the
# running kernel can resume. That needs a reboot, after which install is rerun.
# check and dry-run change nothing.
set -uo pipefail

component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
action=${1:-check}
dropin_name=40-omarchy-gaming-lid-hibernate.conf
dropin_src="$component_dir/$dropin_name"
dropin_dst=${LID_HIBERNATE_DROPIN_DST:-/etc/systemd/logind.conf.d/$dropin_name}
resume_conf=${LID_HIBERNATE_RESUME_CONF:-/etc/mkinitcpio.conf.d/omarchy_resume.conf}
cmdline_file=${LID_HIBERNATE_CMDLINE:-/proc/cmdline}
nvidia_units=(nvidia-hibernate.service nvidia-resume.service)
sudo_cmd=${LID_HIBERNATE_SUDO-sudo}
systemctl_cmd=${LID_HIBERNATE_SYSTEMCTL:-systemctl}
setup_cmd=${LID_HIBERNATE_SETUP:-omarchy-hibernation-setup}
available_cmd=${LID_HIBERNATE_AVAILABLE:-omarchy-hibernation-available}

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR lid-hibernate: %s\n' "$*" >&2; exit 1; }
same() { [[ -r $2 ]] && cmp -s "$1" "$2"; }

configured() { [[ -f $resume_conf ]] && grep -qx 'HOOKS+=(resume)' "$resume_conf"; }
# The running kernel knows where to find the image. Without resume= a
# hibernation still writes the image, but the next boot ignores it and the
# session is lost, so the lid setting waits for this.
can_resume() { grep -qw 'resume=[^ ]*' "$cmdline_file" && "$available_cmd"; }
has_nvidia() { "$systemctl_cmd" cat "${nvidia_units[0]}" >/dev/null 2>&1; }

reload_logind() {
  # Reload rather than restart: restarting systemd-logind ends the session.
  $sudo_cmd "$systemctl_cmd" reload systemd-logind || say "logind did not reload; the lid setting applies after a reboot"
}

install_component() {
  [[ -r $dropin_src ]] || die "component file is missing: $dropin_src"
  if configured; then
    say "Hibernation already set up"
  else
    "$setup_cmd" --force || die "$setup_cmd failed"
    configured || die "$setup_cmd did not set hibernation up (see its message above)"
  fi

  if has_nvidia; then
    local unit
    for unit in "${nvidia_units[@]}"; do
      "$systemctl_cmd" is-enabled --quiet "$unit" && continue
      $sudo_cmd "$systemctl_cmd" enable "$unit" || die "cannot enable $unit"
      say "Enabled $unit"
    done
  fi

  if ! can_resume; then
    say "Reboot so the kernel can resume from hibernation, then rerun: $0 install"
    return 0
  fi
  if same "$dropin_src" "$dropin_dst"; then
    say "Lid setting already installed"
  else
    $sudo_cmd install -Dm644 "$dropin_src" "$dropin_dst" || die "cannot install $dropin_dst"
    reload_logind
    say "Installed $dropin_dst: closing the lid on battery now hibernates"
  fi
}

check_component() {
  local failures=0 unit
  ok() { say "OK   lid-hibernate: $*"; }
  fail() { say "FAIL lid-hibernate: $*"; failures=$((failures + 1)); }
  configured && ok "resume hook configured ($resume_conf)" || fail "hibernation not set up (run install)"
  can_resume && ok "running kernel can resume from hibernation" \
    || fail "running kernel cannot resume yet (no resume= option or not enough swap; reboot after install)"
  if has_nvidia; then
    for unit in "${nvidia_units[@]}"; do
      "$systemctl_cmd" is-enabled --quiet "$unit" && ok "$unit enabled" || fail "$unit not enabled"
    done
  fi
  same "$dropin_src" "$dropin_dst" && ok "lid setting installed ($dropin_dst)" \
    || fail "lid setting missing or outdated: $dropin_dst"
  return "$failures"
}

case $action in
  install) install_component ;;
  uninstall)
    if [[ -e $dropin_dst ]]; then
      $sudo_cmd rm -f -- "$dropin_dst" || die "cannot remove $dropin_dst"
      reload_logind
      say "Removed $dropin_dst: closing the lid on battery suspends again"
    else
      say "Lid setting is not installed"
    fi
    say "Hibernation itself stays set up; omarchy-hibernation-remove takes it out"
    ;;
  dry-run)
    configured || say "Set up hibernation: $setup_cmd --force (swapfile the size of RAM, resume= boot option, boot image rebuild)"
    has_nvidia && say "Enable ${nvidia_units[*]}"
    say "Install $dropin_dst (HandleLidSwitch=hibernate) once the running kernel can resume"
    ;;
  check) check_component ;;
  *) die "unknown action '$action' (install|check|dry-run|uninstall)" ;;
esac
