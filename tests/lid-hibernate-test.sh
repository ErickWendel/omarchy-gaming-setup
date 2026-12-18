#!/usr/bin/env bash
# Lid hibernate component: install sets hibernation up, enables the NVIDIA
# services, and holds the lid setting back until the running kernel can resume.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
script="$repo_dir/components/lid-hibernate/lid-hibernate.sh"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

log="$root/calls"
cat >"$root/setup" <<EOF
#!/bin/bash
echo "setup \$*" >>"$log"
mkdir -p "$root/mkinitcpio" && echo 'HOOKS+=(resume)' >"$root/mkinitcpio/omarchy_resume.conf"
EOF
cat >"$root/systemctl" <<EOF
#!/bin/bash
echo "systemctl \$*" >>"$log"
case "\$1" in
  cat) exit 0 ;;
  enable) echo "\$2" >>"$root/enabled" ;;
  is-enabled) grep -qx "\$3" "$root/enabled" 2>/dev/null ;;
esac
EOF
printf '#!/bin/bash\nexit 0\n' >"$root/available"
chmod +x "$root/setup" "$root/systemctl" "$root/available"
echo "root=UUID=x rw" >"$root/cmdline"

export LID_HIBERNATE_DROPIN_DST="$root/logind/40-omarchy-gaming-lid-hibernate.conf"
export LID_HIBERNATE_RESUME_CONF="$root/mkinitcpio/omarchy_resume.conf"
export LID_HIBERNATE_CMDLINE="$root/cmdline" LID_HIBERNATE_SUDO=
export LID_HIBERNATE_SYSTEMCTL="$root/systemctl" LID_HIBERNATE_SETUP="$root/setup"
export LID_HIBERNATE_AVAILABLE="$root/available"

"$script" check >/dev/null && fail "check passed before install"
"$script" dry-run >/dev/null
grep -Eq "^setup|^systemctl (enable|reload) " "$log" 2>/dev/null && fail "check or dry-run changed something"
: >"$log"

# Before the reboot: hibernation set up, services enabled, lid setting held back.
out=$("$script" install) || fail "install failed"
grep -Fxq "setup --force" "$log" || fail "hibernation setup not run"
grep -Fxq "systemctl enable nvidia-hibernate.service" "$log" || fail "nvidia-hibernate not enabled"
grep -Fxq "systemctl enable nvidia-resume.service" "$log" || fail "nvidia-resume not enabled"
[[ ! -e $LID_HIBERNATE_DROPIN_DST ]] || fail "lid setting installed before the kernel can resume"
[[ $out == *Reboot* ]] || fail "install did not ask for a reboot"

# After the reboot: the kernel has resume=, so the lid setting goes in.
echo "root=UUID=x rw resume=UUID=y resume_offset=123" >"$root/cmdline"
: >"$log"
"$script" install >/dev/null || fail "second install failed"
grep -q "^setup" "$log" && fail "hibernation set up twice"
grep -q "enable nvidia" "$log" && fail "services enabled twice"
grep -q "HandleLidSwitch=hibernate" "$LID_HIBERNATE_DROPIN_DST" || fail "lid setting not installed"
grep -Fxq "systemctl reload systemd-logind" "$log" || fail "logind not reloaded"
"$script" check >/dev/null || fail "check failed after install"

"$script" uninstall >/dev/null || fail "uninstall failed"
[[ ! -e $LID_HIBERNATE_DROPIN_DST ]] || fail "uninstall left the lid setting"
echo "lid-hibernate tests passed"
