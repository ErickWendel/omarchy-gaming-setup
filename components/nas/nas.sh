#!/usr/bin/env bash
# Share the games disk with the laptop: install|check|dry-run|uninstall|stream-key.
# The role in config/machine.json picks the side. server (the desktop) exports
# each games subvolume over NFSv4 to the laptop only, keeps the desktop awake
# while it is mounted, and runs a local-only Netdata the laptop streams to.
# client (the laptop) mounts the shares at the same path on demand, caches what
# it reads on its own SSD, and streams its Netdata to the desktop.
# install uses sudo; check, dry-run and stream-key change nothing.
set -uo pipefail

component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
action=${1:-check}
# shellcheck source=../../scripts/lib/machine.sh
source "$component_dir/../../scripts/lib/machine.sh"

rootfs=${OMARCHY_NAS_ROOTFS:-}          # tests install into a scratch root
sudo_cmd=${OMARCHY_NAS_SUDO-sudo}
systemctl_cmd=${OMARCHY_NAS_SYSTEMCTL:-systemctl}
ufw_cmd=${OMARCHY_NAS_UFW:-ufw}
pkg_add=${OMARCHY_NAS_PKG_ADD:-}
aur_add=${OMARCHY_NAS_AUR_ADD:-}
skip_live=${OMARCHY_NAS_SKIP_LIVE:-0}   # tests: no exportfs/mount/ufw state checks

conf_file=$rootfs/etc/omarchy-nas.conf
bin_dir=$rootfs/usr/local/bin
unit_dir=$rootfs/etc/systemd/system
netdata_dir=$rootfs/etc/netdata
netdata_cloud=$rootfs/var/lib/netdata/cloud.d/cloud.conf
nfs_conf=$rootfs/etc/nfs.conf.d/omarchy-nas.conf
exports_file=$rootfs/etc/exports.d/omarchy-nas.exports
link_exports=$rootfs/etc/exports.d/omarchy-nas-link.exports
link_conf=$rootfs/etc/omarchy-nas-link.conf
link_script=$rootfs/etc/NetworkManager/dispatcher.d/90-omarchy-nas-link
hosts_file=$rootfs/etc/hosts
status_file=$rootfs/run/omarchy-nas/status.json
plugin_id=erickwendel.games-share
plugin_dir=${OMARCHY_NAS_PLUGIN_DIR:-$HOME/.config/omarchy/plugins/$plugin_id}
bar_cmd=${OMARCHY_NAS_BAR:-omarchy}
cache_image=$rootfs/var/cache/omarchy-nas-fscache.img
cache_dir=/var/cache/fscache
cachefilesd_conf=$rootfs/etc/cachefilesd.conf
lease_dir=/run/omarchy-nas/lease
# There while in travel mode (omarchy-nas-offline-root): the units that need
# the desktop's share stay off.
travel_flag=/run/omarchy-nas/travel
lease_unit='run-omarchy\x2dnas-lease.mount'
wifi_conf=$rootfs/etc/modprobe.d/omarchy-nas-wifi.conf
sysctl_conf=$rootfs/etc/sysctl.d/90-omarchy-nas.conf
vfs_cache_pressure=10
mt7921_dir=$rootfs/sys/module/mt7921_common
user_unit_dir=${OMARCHY_NAS_USER_UNIT_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user}

role=$(machine_role)
nas_server=$(machine_get nas.server)
nas_client=$(machine_get nas.client)
nas_lan=$(machine_get nas.lan 192.168.0.0/24)
# Fixed addresses for the share, on top of whatever DHCP gives (see omarchy-nas-link).
link_server=$(machine_get nas.link.server)
link_client=$(machine_get nas.link.client)
nas_root=$(machine_get nas.root /wdblack_4TB)
mapfile -t nas_shares < <(machine_get nas.shares)
cache_gb=$(machine_get nas.cache_gb 200)
mapfile -t local_tools < <(machine_get nas.local_tools)
tools_dir=${OMARCHY_NAS_TOOLS_DIR:-$HOME/.local/share/omarchy-nas/steam-tools}
steam_common=$nas_root/SteamLibrary/steamapps/common
local_prefixes=$(machine_get nas.local_prefixes true)
stream_key_config=$(machine_get nas.netdata_stream_key)
gpu_vendor=$(machine_get gpu.vendor NVIDIA)

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR nas: %s\n' "$*" >&2; exit 1; }
same() { [[ -r $2 ]] && cmp -s "$1" "$2"; }
as_root() { $sudo_cmd "$@"; }

# Write stdin to a root-owned file only when it differs; prints nothing if same.
put() {
  local dest=$1 mode=${2:-644} tmp
  tmp=$(mktemp) || die "mktemp failed"
  cat >"$tmp"
  # Some targets (Netdata's state directory) only root can read.
  if same "$tmp" "$dest" || { [[ ! -r $dest ]] && as_root cmp -s "$tmp" "$dest" 2>/dev/null; }; then
    rm -f -- "$tmp"; return 0
  fi
  as_root install -Dm"$mode" "$tmp" "$dest" || { rm -f -- "$tmp"; die "cannot write $dest"; }
  rm -f -- "$tmp"
  say "Wrote ${dest#"$rootfs"}"
}

# Netdata's access lists take simple patterns, not CIDR: 192.168.0.0/24 -> 192.168.0.*
lan_pattern() {
  local net=${nas_lan%/*} bits=${nas_lan#*/} IFS=.
  read -r a b c _ <<<"$net"
  case $bits in
    24) printf '%s.%s.%s.*' "$a" "$b" "$c" ;;
    16) printf '%s.%s.*' "$a" "$b" ;;
    8) printf '%s.*' "$a" ;;
    *) die "nas.lan must be a /8, /16 or /24 network, got $nas_lan" ;;
  esac
}

# set_ini FILE SECTION KEY VALUE...: set Netdata-style "key = value" lines in
# place, keeping everything else (and the file's comments) as it was.
set_ini() {
  local file=$1 tmp
  shift
  tmp=$(mktemp) || die "mktemp failed"
  [[ -r $file ]] && cat -- "$file" >"$tmp"
  python3 - "$tmp" "$@" <<'PY' || die "cannot edit $file"
import re, sys
path, args = sys.argv[1], sys.argv[2:]
lines = open(path).read().splitlines()
for i in range(0, len(args), 3):
    section, key, value = args[i:i + 3]
    want = f"    {key} = {value}"
    start = next((n for n, l in enumerate(lines) if l.strip() == f"[{section}]"), None)
    if start is None:
        lines += ["", f"[{section}]", want]
        continue
    end = next((n for n in range(start + 1, len(lines)) if lines[n].lstrip().startswith("[")), len(lines))
    pat = re.compile(r"^\s*#?\s*" + re.escape(key) + r"\s*=")
    hit = next((n for n in range(start + 1, end) if pat.match(lines[n])), None)
    if hit is None:
        lines.insert(start + 1, want)
    else:
        lines[hit] = want
open(path, "w").write("\n".join(lines).lstrip("\n") + "\n")
PY
  put "$file" 644 <"$tmp"
  rm -f -- "$tmp"
}

install_packages() {
  local pkg needed=()
  for pkg in "$@"; do pacman -Q "$pkg" >/dev/null 2>&1 || needed+=("$pkg"); done
  ((${#needed[@]})) || return 0
  say "Installing packages: ${needed[*]}"
  if [[ -n $pkg_add ]]; then $pkg_add "${needed[@]}"
  elif command -v omarchy-pkg-add >/dev/null 2>&1; then omarchy-pkg-add "${needed[@]}"
  else as_root pacman -S --needed --noconfirm "${needed[@]}"
  fi || die "package installation failed: ${needed[*]}"
}

install_aur() {
  local pkg needed=()
  for pkg in "$@"; do pacman -Q "$pkg" >/dev/null 2>&1 || needed+=("$pkg"); done
  ((${#needed[@]})) || return 0
  say "Installing AUR packages: ${needed[*]}"
  if [[ -n $aur_add ]]; then $aur_add "${needed[@]}"
  elif command -v omarchy-pkg-aur-add >/dev/null 2>&1; then omarchy-pkg-aur-add "${needed[@]}"
  else yay -S --needed --noconfirm "${needed[@]}"
  fi || die "AUR installation failed: ${needed[*]}"
}

enable_now() { as_root "$systemctl_cmd" enable --now "$@" || die "cannot enable $*"; }

ufw_allow() {
  local port=$1 why=$2
  ((skip_live)) && return 0
  if as_root "$ufw_cmd" status 2>/dev/null | grep -Eq "^${port}/tcp +ALLOW +${nas_lan//./\\.} +# ${why}\$"; then
    return 0
  fi
  as_root "$ufw_cmd" allow from "$nas_lan" to any port "$port" proto tcp comment "$why" >/dev/null \
    || die "cannot open TCP $port to $nas_lan in ufw"
  say "ufw: TCP $port open to $nas_lan ($why)"
}

netdata_common() {
  # Local only: no Netdata Cloud, no anonymous statistics.
  printf '[global]\n    enabled = no\n' | put "$netdata_cloud" 644
  [[ -e $netdata_dir/.opt-out-from-anonymous-statistics ]] \
    || as_root install -Dm644 /dev/null "$netdata_dir/.opt-out-from-anonymous-statistics"
}

# The bar plugin and the status helper it polls, on both machines.
install_bar_plugin() {
  put "$bin_dir/omarchy-nas-status" 755 <"$component_dir/omarchy-nas-status"
  if ! diff -rq "$component_dir/plugin" "$plugin_dir" >/dev/null 2>&1; then
    mkdir -p -- "$plugin_dir" && cp -r -- "$component_dir/plugin/." "$plugin_dir/" || die "cannot install $plugin_dir"
    say "Installed the Games share bar plugin ($plugin_dir)"
    # A running shell keeps the old widget; only the live install may reload it.
    if [ -z "${OMARCHY_NAS_PLUGIN_DIR:-}" ] && command -v omarchy-restart-shell >/dev/null 2>&1; then
      omarchy-restart-shell >/dev/null 2>&1 || say "Reload the bar to see the new widget: omarchy restart shell"
    fi
  fi
  if command -v "$bar_cmd" >/dev/null 2>&1 && ! grep -q "$plugin_id" "$HOME/.config/omarchy/shell.json" 2>/dev/null; then
    sleep 2 # the shell picks the new plugin folder up first
    OMARCHY_PATH=${OMARCHY_PATH:-/usr/share/omarchy} "$bar_cmd" bar put "$plugin_id" --section right >/dev/null 2>&1 && say "Put the Games share widget on the bar" \
      || say "Add the Games share widget to the bar: omarchy bar put $plugin_id --section right"
  fi
}

check_bar_plugin() {
  same "$component_dir/omarchy-nas-status" "$bin_dir/omarchy-nas-status" && ok "status helper installed" \
    || fail "$bin_dir/omarchy-nas-status missing or outdated"
  diff -rq "$component_dir/plugin" "$plugin_dir" >/dev/null 2>&1 && ok "bar plugin installed" \
    || fail "bar plugin missing or outdated: $plugin_dir"
}

# Netdata 2.x still reports Cloud as "available" with cloud.conf disabled;
# what matters is that the agent is not claimed and holds no Cloud link.
netdata_cloud_check() {
  local aclk
  if ((skip_live)); then
    grep -qx '    enabled = no' "$netdata_cloud" 2>/dev/null && ok "Netdata Cloud disabled" || fail "Netdata Cloud not disabled"
    return
  fi
  aclk=$(curl -s --max-time 3 http://localhost:19999/api/v1/aclk) || { fail "Netdata API not answering on :19999"; return; }
  if [[ $aclk == *'"agent-claimed":false'* && $aclk == *'"online":false'* ]]; then
    ok "Netdata local only (not claimed, no Cloud connection)"
  else
    fail "Netdata is claimed or connected to Netdata Cloud"
  fi
}

# Files (Nautilus): ~/wdblack_4TB in Home and in the sidebar, as on the desktop.
bookmarks_file=${OMARCHY_NAS_BOOKMARKS:-$HOME/.config/gtk-3.0/bookmarks}
home_link=${OMARCHY_NAS_HOME_LINK:-$HOME/$(basename -- "$nas_root")}
add_files_bookmark() {
  if [[ ! -e $home_link && ! -L $home_link ]]; then
    ln -s -- "$nas_root" "$home_link" && say "Linked $home_link -> $nas_root"
  fi
  local entry="file://$home_link $(basename -- "$nas_root")"
  # An earlier release bookmarked the mount point itself; point it at the link.
  if [[ -f $bookmarks_file ]] && grep -q "^file://$nas_root\( \|\$\)" "$bookmarks_file"; then
    sed -i "\\#^file://$nas_root\\( \\|\$\\)#d" "$bookmarks_file"
  fi
  grep -qxF "$entry" "$bookmarks_file" 2>/dev/null && return 0
  mkdir -p -- "$(dirname -- "$bookmarks_file")" && printf '%s\n' "$entry" >>"$bookmarks_file" \
    && say "Added $home_link to the Files sidebar"
}

stream_key() {
  [[ -r $conf_file ]] && sed -n 's/^NAS_STREAM_KEY=//p' "$conf_file"
}

# The share's own pair of addresses: each machine holds one on its active link.
# The laptop reaches the desktop through a name in /etc/hosts (nas.server), as
# .local names go to mDNS, which answers with the DHCP address.
install_link() {
  [[ -n $link_server && -n $link_client ]] || return 0
  local own=$link_server
  [[ $role == client ]] && own=$link_client
  [[ ${link_server%.*} == "${link_client%.*}" ]] || die "nas.link addresses must share their first three numbers"
  put "$link_conf" 644 <<LINK
# Managed by omarchy-gaming-setup components/nas from config/machine.json
LINK_ADDR=$own
LINK_BITS=24
LINK_NET=${link_server%.*}.0/24
LINK
  put "$link_script" 755 <"$component_dir/omarchy-nas-link"
  if [[ $role == server ]]; then
    # Its own file: omarchy-nas-allow rewrites the other one with DHCP addresses.
    local share path
    for share in "${nas_shares[@]}"; do
      path=$nas_root/$share
      say "$path $link_client(rw,sync,no_subtree_check,fsid=$(printf '%s' "$path" | cksum | awk '{ print $1 % 2147483647 + 1 }'))"
    done | put "$link_exports" 644
    ((skip_live)) || as_root exportfs -ra || die "exportfs -ra failed"
    local nas_lan=$link_client
    ufw_allow 2049 omarchy-nas-link-nfs
    ufw_allow 20048 omarchy-nas-link-mountd
    ufw_allow 19999 omarchy-nas-link-netdata
  elif [[ $nas_server != *.* ]]; then
    { [[ -r $hosts_file ]] && grep -v ' # omarchy-nas link$' "$hosts_file"
      say "$link_server $nas_server # omarchy-nas link"
    } | put "$hosts_file" 644
  fi
  ((skip_live)) || as_root "$link_script" - up || die "could not set the share address $own"
}

check_link() {
  [[ -n $link_server && -n $link_client ]] || return 0
  local own=$link_server
  [[ $role == client ]] && own=$link_client
  same "$component_dir/omarchy-nas-link" "$link_script" && grep -qx "LINK_ADDR=$own" "$link_conf" 2>/dev/null \
    || { fail "fixed share address not installed (run install)"; return; }
  ((skip_live)) && { ok "fixed share address $own"; return; }
  local dev
  dev=$(ip -o -4 addr show | awk -v a="$own/24" '$4 == a {print $2}')
  [[ -n $dev ]] && ok "fixed share address $own on $dev" || fail "fixed share address $own is on no link"
}

# ---------------------------------------------------------------- server ----

install_server() {
  local share key pattern
  [[ $nas_client != LAPTOP-HOSTNAME.local ]] || die "set nas.client in config/machine.json to the laptop's <hostname>.local"
  for share in "${nas_shares[@]}"; do
    [[ -d $rootfs$nas_root/$share ]] || die "share folder is missing: $nas_root/$share"
  done
  install_packages nfs-utils netdata

  key=$(stream_key)
  [[ -n $key ]] || key=$(cat /proc/sys/kernel/random/uuid)
  {
    say "# Managed by omarchy-gaming-setup components/nas from config/machine.json"
    say "NAS_ROLE=server"
    say "NAS_CLIENT=$nas_client"
    say "NAS_ROOT=$nas_root"
    say "NAS_SHARES=\"${nas_shares[*]}\""
    say "NAS_STREAM_KEY=$key"
    say "NAS_GPU_VENDOR=$gpu_vendor"
  } | put "$conf_file" 644

  put "$nfs_conf" 644 <"$component_dir/nfs.conf"
  put "$bin_dir/omarchy-nas-allow" 755 <"$component_dir/omarchy-nas-allow"
  put "$bin_dir/omarchy-nas-sleep-guard" 755 <"$component_dir/omarchy-nas-sleep-guard"
  local unit
  for unit in omarchy-nas-allow.service omarchy-nas-allow.timer omarchy-nas-sleep-guard.service; do
    put "$unit_dir/$unit" 644 <"$component_dir/$unit"
  done
  as_root "$systemctl_cmd" daemon-reload

  ufw_allow 2049 omarchy-nas-nfs
  ufw_allow 20048 omarchy-nas-mountd
  ufw_allow 19999 omarchy-nas-netdata

  enable_now nfs-server.service
  install_link
  # Fills in the exports when the laptop is on the network, and on every
  # address change after that.
  as_root "$systemctl_cmd" start omarchy-nas-allow.service || say "omarchy-nas-allow failed; see journalctl -u omarchy-nas-allow"
  enable_now omarchy-nas-allow.timer omarchy-nas-sleep-guard.service

  pattern="$(lan_pattern)${link_client:+ $link_client}"
  set_ini "$netdata_dir/netdata.conf" \
    web "bind to" "*" \
    web "allow connections from" "localhost $pattern" \
    web "allow dashboard from" "localhost $pattern" \
    web "allow streaming from" "$pattern"
  set_ini "$netdata_dir/stream.conf" \
    "$key" enabled yes \
    "$key" "allow from" "$pattern" \
    "$key" "type" api
  netdata_common
  enable_now netdata.service
  as_root "$systemctl_cmd" restart netdata.service || true
  install_bar_plugin
  install_steam_sync export
  install_offline_service
  say "Server ready. The laptop's config/machine.json needs nas.netdata_stream_key = $key"
}

check_server() {
  local failures=0 share unit
  ok() { say "OK   nas: $*"; }
  fail() { say "FAIL nas: $*"; failures=$((failures + 1)); }
  [[ -r $conf_file ]] && grep -qx "NAS_CLIENT=$nas_client" "$conf_file" \
    && ok "server settings for $nas_client" || fail "$conf_file missing or out of date (run install)"
  same "$component_dir/nfs.conf" "$nfs_conf" && ok "NFS server settings (v3 for games, fixed mountd port)" || fail "$nfs_conf missing or outdated"
  for unit in omarchy-nas-allow omarchy-nas-sleep-guard; do
    same "$component_dir/$unit" "$bin_dir/$unit" && ok "$unit installed" || fail "$bin_dir/$unit missing or outdated"
  done
  for unit in omarchy-nas-allow.service omarchy-nas-allow.timer omarchy-nas-sleep-guard.service; do
    same "$component_dir/$unit" "$unit_dir/$unit" || fail "$unit_dir/$unit missing or outdated"
  done
  for unit in nfs-server.service omarchy-nas-allow.timer omarchy-nas-sleep-guard.service netdata.service; do
    "$systemctl_cmd" is-active --quiet "$unit" && ok "$unit running" || fail "$unit not running"
  done
  if [[ -r $exports_file ]]; then
    for share in "${nas_shares[@]}"; do
      grep -q "^$nas_root/$share " "$exports_file" || fail "$nas_root/$share not exported"
    done
    ok "exports: $(sed -n '1s/.*; //p' "$exports_file")"
  else
    say "INFO nas: no exports yet; they appear once $nas_client is on the network"
  fi
  check_link
  netdata_cloud_check
  check_bar_plugin
  check_steam_sync export
  check_offline
  if [[ -r $status_file ]]; then
    ok "sleep guard: $(python3 -c 'import json, sys
s = json.load(open(sys.argv[1]))
print(len(s["clients"]), "client(s), sleep blocked:", s["sleep_blocked"])' "$status_file")"
  fi
  return "$failures"
}

# ---------------------------------------------------------------- client ----

# Steam's Linux runtimes set up a container on every launch: about 9,000
# hard links in the runtime's var/ the first time, which takes minutes at Wi-Fi
# round-trip times. The laptop keeps its own copy of each runtime folder,
# bind-mounted over the shared path whenever SteamLibrary is mounted, so Steam
# sees the same paths while that churn stays on the local SSD. Steam updates
# the copy in place like any other install.
install_local_tools() {
  local tool path unit share_unit
  share_unit=$(mount_unit_name "$nas_root/SteamLibrary" .mount)
  for tool in "${local_tools[@]}"; do
    path=$steam_common/$tool
    if [[ ! -d $tools_dir/$tool ]]; then
      timeout 30 test -d "$path" || { say "Skipping local $tool: not in the shared library"; continue; }
      say "Copying $tool to $tools_dir (once)"
      mkdir -p -- "$tools_dir" && rsync -a --exclude /var/ "$path/" "$tools_dir/$tool/" \
        || die "cannot copy $path"
      mkdir -p -- "$tools_dir/$tool/var"
    fi
    unit=$(mount_unit_name "$path" .mount)
    put "$unit_dir/$unit" 644 <<UNIT
[Unit]
Description=Laptop-local Steam runtime over the shared $tool
ConditionPathExists=!$travel_flag
BindsTo=$share_unit
After=$share_unit

[Mount]
What=$tools_dir/$tool
Where=$path
Type=none
Options=bind

[Install]
WantedBy=$share_unit
UNIT
  done
}

# Emulator saves change on both machines, so the games' hour-long attribute
# cache would show the laptop yesterday's save after a session on the desktop.
# These folders get mounts of their own over the share: attributes last 3 s,
# files are checked on open (no nocto) and FS-Cache is off.
live_dirs=(saves storage)
install_live_saves() {
  local dir path share_unit
  share_unit=$(mount_unit_name "$nas_root/Emulation" .mount)
  for dir in "${live_dirs[@]}"; do
    path=$nas_root/Emulation/$dir
    put "$unit_dir/$(mount_unit_name "$path" .mount)" 644 <<UNIT
[Unit]
Description=Emulator $dir from the desktop, always fresh
ConditionPathExists=!$travel_flag
BindsTo=$share_unit
After=$share_unit

[Mount]
What=$nas_server:$path
Where=$path
Type=nfs
Options=nfsvers=3,proto=tcp,port=2049,mountport=20048,mountproto=tcp,hard,timeo=50,retrans=3,noatime,actimeo=3,nosharecache,local_lock=all,_netdev
TimeoutSec=20

[Install]
WantedBy=$share_unit
UNIT
  done
}

# Each shared game's Proton prefix runs from the laptop's SSD and syncs back
# in the background; see omarchy-nas-prefixes for why and how.
install_local_prefixes() {
  local share_unit view_unit
  share_unit=$(mount_unit_name "$nas_root/SteamLibrary" .mount)
  view_unit=$(mount_unit_name /run/omarchy-nas/compatdata .mount)
  put "$bin_dir/omarchy-nas-prefixes" 755 <"$component_dir/omarchy-nas-prefixes"
  put "$bin_dir/omarchy-nas-warm" 755 <"$component_dir/omarchy-nas-warm"
  # The sync's view of the desktop's prefixes: its own mount, not a bind of
  # SteamLibrary, so attributes last 3 s instead of the games' hour and a
  # save made on the desktop is seen on the next pass.
  put "$unit_dir/$view_unit" 644 <<UNIT
[Unit]
Description=The desktop's Proton prefixes, as the prefix sync sees them
ConditionPathExists=!$travel_flag
BindsTo=$share_unit
After=$share_unit

[Mount]
What=$nas_server:$nas_root/SteamLibrary/steamapps/compatdata
Where=/run/omarchy-nas/compatdata
Type=nfs
Options=nfsvers=3,proto=tcp,port=2049,mountport=20048,mountproto=tcp,hard,timeo=50,retrans=3,noatime,actimeo=3,nosharecache,local_lock=all,_netdev
TimeoutSec=20
UNIT
  put "$unit_dir/omarchy-nas-prefixes.service" 644 <<UNIT
[Unit]
Description=Run the shared games' Proton prefixes from the laptop
ConditionPathExists=!$travel_flag
BindsTo=$share_unit
After=$share_unit $view_unit
Wants=$view_unit

[Service]
Type=oneshot
RemainAfterExit=yes
TimeoutStartSec=infinity
TimeoutStopSec=15min
ExecStart=/usr/local/bin/omarchy-nas-prefixes start
ExecStop=/usr/local/bin/omarchy-nas-prefixes stop

[Install]
WantedBy=$share_unit
UNIT
  put "$unit_dir/omarchy-nas-prefixes-sync.service" 644 <<UNIT
[Unit]
Description=Upload changed Proton prefixes to the desktop
ConditionPathExists=!$travel_flag
Requisite=omarchy-nas-prefixes.service
After=omarchy-nas-prefixes.service

[Service]
Type=oneshot
Nice=10
IOSchedulingClass=idle
# Stopped halfway when the share goes; "prefixes stop" uploads the rest.
SuccessExitStatus=SIGTERM
ExecStart=/usr/local/bin/omarchy-nas-prefixes sync
UNIT
  put "$unit_dir/omarchy-nas-prefixes-sync.timer" 644 <<UNIT
[Unit]
Description=Upload changed Proton prefixes to the desktop every minute

[Timer]
OnBootSec=2min
OnUnitInactiveSec=1min
AccuracySec=10s

[Install]
WantedBy=timers.target
UNIT
}

# Wine asks for free space hundreds of times a second while a game loads, and
# NFS cannot cache that answer; steam-sync preloads this into games played
# from the share. See statfs-cache.c. Built twice: a preload only loads into
# processes of its own word size, and 32-bit games (Need for Speed Most Wanted
# ran at 2-5 FPS with its trailer looping forever without it, ~220 FPS with
# it) need the 32-bit one. Launch options name both, as Steam does for its
# overlay; the loader skips the one of the other size.
statfs_lib=${OMARCHY_NAS_STATFS_LIB:-$HOME/.local/lib/omarchy-nas/libstatfs-cache.so}
statfs_lib32=${OMARCHY_NAS_STATFS_LIB32:-$HOME/.local/lib/omarchy-nas/i386/libstatfs-cache.so}
build_statfs_cache() { # dest [cc flags...]
  local dest=$1 tmp; shift
  tmp=$(mktemp) || die "mktemp failed"
  cc -O2 -shared -fPIC "$@" -o "$tmp" "$component_dir/statfs-cache.c" -ldl || { rm -f -- "$tmp"; return 1; }
  mkdir -p -- "$(dirname -- "$dest")"
  if cmp -s -- "$tmp" "$dest"; then rm -f -- "$tmp"; else install -m 755 -- "$tmp" "$dest" && rm -f -- "$tmp" && say "Built $dest"; fi
}
install_statfs_cache() {
  command -v cc >/dev/null || install_packages gcc
  build_statfs_cache "$statfs_lib" || die "cannot build statfs-cache.c"
  install_packages lib32-glibc lib32-gcc-libs
  build_statfs_cache "$statfs_lib32" -m32 || say "could not build the 32-bit free-space cache (is multilib enabled?)"
}

# The desktop exports its Steam setup into the share; the laptop pulls it when
# it changes, so games installed on the desktop appear there on their own.
# User units: both need the user's Steam folder, and the pull restarts Steam
# in the user's session.
install_steam_sync() {
  local mode=$1 name what every
  put "$bin_dir/omarchy-nas-steam" 755 <"$component_dir/omarchy-nas-steam"
  if [[ $mode == export ]]; then
    name=omarchy-nas-steam-export what="Export the desktop's Steam setup for the laptop" every=5min
  else
    name=omarchy-nas-steam-pull what="Add the desktop's games and Steam setup" every=5min
  fi
  mkdir -p -- "$user_unit_dir" || die "cannot create $user_unit_dir"
  write_user_unit "$name.service" <<UNIT
[Unit]
Description=$what

[Service]
Type=oneshot
Nice=10
IOSchedulingClass=idle
ExecStart=/usr/local/bin/omarchy-nas-steam $mode
UNIT
  write_user_unit "$name.timer" <<UNIT
[Unit]
Description=$what every $every

[Timer]
OnStartupSec=1min
OnUnitInactiveSec=$every
AccuracySec=30s

[Install]
WantedBy=timers.target
UNIT
  "$systemctl_cmd" --user daemon-reload || true
  "$systemctl_cmd" --user enable --now "$name.timer" || die "cannot enable $name.timer"
}

write_user_unit() {
  local dest=$user_unit_dir/$1 tmp
  tmp=$(mktemp) || die "mktemp failed"
  cat >"$tmp"
  if same "$tmp" "$dest"; then rm -f -- "$tmp"; return 0; fi
  install -m644 -- "$tmp" "$dest" && rm -f -- "$tmp" && say "Wrote $dest"
}

check_steam_sync() {
  local name=omarchy-nas-steam-$1
  [[ -x $bin_dir/omarchy-nas-steam ]] && cmp -s "$component_dir/omarchy-nas-steam" "$bin_dir/omarchy-nas-steam" \
    && "$systemctl_cmd" --user is-active --quiet "$name.timer" \
    && ok "Steam setup ${1}ed every 5 min ($name.timer)" || fail "$name.timer or omarchy-nas-steam missing or outdated (run install)"
}

# Games downloaded for a trip (omarchy-nas-offline): a user service on both PCs;
# the laptop also gets a root helper for mounts and cache space, run through
# three units that a polkit rule lets this user start and stop.
lib_dir=$rootfs/usr/local/lib/omarchy-nas
polkit_rule=$rootfs/etc/polkit-1/rules.d/50-omarchy-nas-offline.rules
offline_units=(omarchy-nas-travel.service omarchy-nas-offline-binds.service omarchy-nas-cache-space.service omarchy-nas-cache-space.timer)
install_offline_service() {
  put "$lib_dir/omarchy_nas_sync.py" 644 <"$component_dir/omarchy_nas_sync.py"
  put "$bin_dir/omarchy-nas-offline" 755 <"$component_dir/omarchy-nas-offline"
  install_packages python-vdf rsync
  mkdir -p -- "$user_unit_dir" || die "cannot create $user_unit_dir"
  write_user_unit omarchy-nas-offline.service <<UNIT
[Unit]
Description=Games downloaded to the laptop, and their sync with the desktop

[Service]
ExecStart=/usr/local/bin/omarchy-nas-offline watch
Restart=always
RestartSec=10
Nice=10
IOSchedulingClass=idle

[Install]
WantedBy=default.target
UNIT
  "$systemctl_cmd" --user daemon-reload || true
  "$systemctl_cmd" --user enable omarchy-nas-offline.service >/dev/null 2>&1
  "$systemctl_cmd" --user restart omarchy-nas-offline.service \
    || say "omarchy-nas-offline did not start; see journalctl --user -u omarchy-nas-offline"
}

sync_shares=(SteamLibrary Games Launchers Emulation)
install_offline_root() {
  local share path unit share_unit
  share_unit=$(mount_unit_name "$nas_root/SteamLibrary" .mount)
  put "$bin_dir/omarchy-nas-offline-root" 755 <"$component_dir/omarchy-nas-offline-root"
  # The sync's own view of the shares: under the laptop's copies bound over
  # them, attributes 3 s old at most, no FS-Cache (a download would fill it
  # with what is on the SSD anyway), and soft, so leaving home ends a copy
  # with an error instead of hanging it. Copies are renamed into place whole.
  for share in "${sync_shares[@]}"; do
    [[ " ${nas_shares[*]} " == *" $share "* ]] || continue
    path=/run/omarchy-nas/sync/$share
    unit=$(mount_unit_name "$path" .mount)
    put "$unit_dir/$unit" 644 <<UNIT
[Unit]
Description=The desktop's $share, as the offline games sync sees it
ConditionPathExists=!$travel_flag
BindsTo=$share_unit
After=$share_unit

[Mount]
What=$nas_server:$nas_root/$share
Where=$path
Type=nfs
Options=nfsvers=3,proto=tcp,port=2049,mountport=20048,mountproto=tcp,nconnect=4,soft,timeo=100,retrans=3,noatime,actimeo=3,nosharecache,local_lock=all,_netdev
TimeoutSec=20

[Install]
WantedBy=$share_unit
UNIT
  done
  put "$unit_dir/omarchy-nas-travel.service" 644 <<UNIT
[Unit]
Description=Travel mode: the laptop's own games where the desktop's share was

[Service]
Type=oneshot
RemainAfterExit=yes
TimeoutStartSec=15min
TimeoutStopSec=2min
ExecStart=/usr/local/bin/omarchy-nas-offline-root travel-on
ExecStop=/usr/local/bin/omarchy-nas-offline-root travel-off
UNIT
  put "$unit_dir/omarchy-nas-offline-binds.service" 644 <<UNIT
[Unit]
Description=Play the downloaded games from the laptop at home
ConditionPathExists=!$travel_flag
After=$share_unit

[Service]
Type=oneshot
ExecStart=/usr/local/bin/omarchy-nas-offline-root binds

[Install]
WantedBy=$share_unit
UNIT
  put "$unit_dir/omarchy-nas-cache-space.service" 644 <<UNIT
[Unit]
Description=Keep the games cache from filling the SSD
RequiresMountsFor=$cache_dir
After=cachefilesd.service

[Service]
Type=oneshot
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=20min
ExecStart=/usr/local/bin/omarchy-nas-offline-root space
UNIT
  put "$unit_dir/omarchy-nas-cache-space.timer" 644 <<UNIT
[Unit]
Description=Keep the games cache from filling the SSD, every 5 minutes

[Timer]
OnBootSec=3min
OnUnitInactiveSec=5min
AccuracySec=30s

[Install]
WantedBy=timers.target
UNIT
  # Only root can read this folder, so put compares through sudo.
  put "$polkit_rule" 644 <<RULE
// Managed by omarchy-gaming-setup components/nas: the Games share widget
// switches travel mode and makes room for downloads without a password.
polkit.addRule(function(action, subject) {
  if (action.id == "org.freedesktop.systemd1.manage-units" && subject.user == "$(id -un)" &&
      ["omarchy-nas-travel.service", "omarchy-nas-offline-binds.service",
       "omarchy-nas-cache-space.service"].indexOf(action.lookup("unit")) >= 0 &&
      ["start", "stop"].indexOf(action.lookup("verb")) >= 0)
    return polkit.Result.YES;
});
RULE
}

check_offline() {
  same "$component_dir/omarchy-nas-offline" "$bin_dir/omarchy-nas-offline" \
    && same "$component_dir/omarchy_nas_sync.py" "$lib_dir/omarchy_nas_sync.py" \
    && "$systemctl_cmd" --user is-active --quiet omarchy-nas-offline.service \
    && ok "offline games service running" || fail "omarchy-nas-offline missing, outdated or not running (run install)"
  [[ $role == client ]] || return 0
  same "$component_dir/omarchy-nas-offline-root" "$bin_dir/omarchy-nas-offline-root" \
    && "$systemctl_cmd" is-active --quiet omarchy-nas-cache-space.timer \
    && ok "travel mode and cache space helper installed" || fail "omarchy-nas-offline-root missing or outdated (run install)"
}

mount_unit_name() { systemd-escape --path ${2:+--suffix="${2#.}"} "$1"; }

# Raising nas.cache_gb grows the cache in place, mounted or not, keeping what
# is in it. A lower number is ignored: ext4 cannot shrink while mounted.
grow_cache() {
  local now_gb avail_gb dev
  now_gb=$(($(stat -c %s -- "$cache_image") / 1073741824))
  ((now_gb < cache_gb)) || return 0
  avail_gb=$(df -BG --output=avail "$(dirname -- "$cache_image")" | tail -1 | tr -dc 0-9)
  ((avail_gb > 50)) || { say "Cache stays at ${now_gb}G: only ${avail_gb}G free on the SSD"; return 0; }
  as_root truncate -s "${cache_gb}G" "$cache_image" || die "cannot grow $cache_image"
  dev=$(findmnt -no SOURCE "$rootfs$cache_dir" 2>/dev/null)
  if [[ -n $dev ]]; then
    as_root losetup -c "$dev" || die "cannot resize $dev"
  else
    dev=$cache_image
    as_root e2fsck -fp "$cache_image" >/dev/null
    (($? <= 1)) || die "cannot check $cache_image"
  fi
  as_root resize2fs "$dev" >/dev/null 2>&1 || die "cannot resize the cache filesystem"
  say "Grew the cache from ${now_gb}G to ${cache_gb}G"
}

install_client() {
  local share path name key=$stream_key_config
  [[ -n $key ]] || die "set nas.netdata_stream_key in config/machine.json (on the desktop: components/nas/nas.sh stream-key)"
  install_packages nfs-utils netdata
  install_aur cachefilesd
  install_link
  {
    say "# Managed by omarchy-gaming-setup components/nas from config/machine.json"
    say "NAS_ROLE=client"
    say "NAS_SERVER=$nas_server"
    say "NAS_ROOT=$nas_root"
    say "NAS_SHARES=\"${nas_shares[*]}\""
    say "NAS_USER=$(id -un)"
    say "NAS_GPU_VENDOR=$gpu_vendor"
  } | put "$conf_file" 644

  # An ext4 image holds the cache: cachefilesd only culls by free space, so a
  # filesystem of its own is what caps it at cache_gb. The image is sparse and
  # takes only what the cache holds; omarchy-nas-cache-space trims it and
  # keeps it from filling the SSD.
  if [[ ! -e $cache_image ]]; then
    local avail_gb
    avail_gb=$(df -BG --output=avail "$(dirname -- "$cache_image")" | tail -1 | tr -dc 0-9)
    ((skip_live || avail_gb > 60)) || die "only ${avail_gb}G free on the SSD: no room for a cache"
    as_root install -d -m755 "$(dirname -- "$cache_image")"
    as_root touch "$cache_image"
    as_root chattr +C "$cache_image" 2>/dev/null || true   # no copy-on-write on btrfs
    as_root truncate -s "${cache_gb}G" "$cache_image" || die "cannot create $cache_image"
    as_root mkfs.ext4 -q -L omarchy-fscache "$cache_image" || die "cannot format $cache_image"
    say "Created a ${cache_gb}G cache image at ${cache_image#"$rootfs"}"
  else
    grow_cache
  fi
  put "$unit_dir/$(mount_unit_name "$cache_dir" .mount)" 644 <<EOF
[Unit]
Description=Local cache for the desktop's games disk (FS-Cache)

[Mount]
What=${cache_image#"$rootfs"}
Where=$cache_dir
Type=ext4
# relatime, not noatime: cachefilesd drops the files read longest ago.
Options=loop,relatime,user_xattr

[Install]
WantedBy=local-fs.target
EOF
  put "$cachefilesd_conf" 644 <<EOF
# Managed by omarchy-gaming-setup components/nas
dir $cache_dir
tag omarchy-nas
brun 10%
bcull 7%
bstop 3%
frun 10%
fcull 7%
fstop 3%
EOF
  as_root install -d -m755 "$unit_dir/cachefilesd.service.d"
  put "$unit_dir/cachefilesd.service.d/omarchy-nas.conf" 644 <<EOF
[Unit]
RequiresMountsFor=$cache_dir
EOF

  # On demand, at the desktop's paths, so its shortcuts and configs work here.
  # NFSv3, not v4: Wine reads two extended attributes on every file it looks
  # at (DOSATTRIB, WINEREPARSE), and v4.2 sends each to the desktop, uncached
  # when the file has none: 190k round trips in one session, minutes of black
  # screen in Forza Horizon 5. v4.1 drops those but still sends an OPEN and a
  # CLOSE for every file; v3 has neither, so once attributes and permissions
  # are cached (omarchy-nas-prewarm) a game opens its files with no network
  # traffic at all: 3,000 of FH5's files in 0.03 s instead of 27 s.
  # actimeo=3600 + nocto: game files change only when Steam updates them on
  # the desktop, and one machine plays at a time, so attributes are trusted
  # for an hour; omarchy-nas-prewarm refreshes them when a game's build changes.
  # local_lock=all: locks stay on the laptop (v3 locking would need lockd and
  # statd through the firewall, for files only one machine uses at a time).
  # hard: a dropped Wi-Fi link pauses the game instead of corrupting files;
  # timeo=50 retries a lost request after 5 s instead of 15.
  # nconnect=4: four TCP connections, so one lost Wi-Fi packet does not stall
  # every read behind it. port/mountport: no rpcbind lookup, so the desktop's
  # firewall only opens 2049 and 20048.
  for share in "${nas_shares[@]}"; do
    path=$nas_root/$share
    name=$(mount_unit_name "$path" "")
    put "$unit_dir/$name.mount" 644 <<EOF
[Unit]
Description=Desktop games disk: $share
Wants=network-online.target $lease_unit
After=network-online.target cachefilesd.service

[Mount]
What=$nas_server:$path
Where=$path
Type=nfs
Options=nfsvers=3,proto=tcp,port=2049,mountport=20048,mountproto=tcp,nconnect=4,hard,timeo=50,retrans=3,noatime,nocto,actimeo=3600,local_lock=all,fsc,_netdev,x-gvfs-show,x-gvfs-name=$share,x-gvfs-icon=drive-harddisk
TimeoutSec=20
EOF
    put "$unit_dir/$name.automount" 644 <<EOF
[Unit]
Description=Mount the desktop's $share on first use

[Automount]
Where=$path
TimeoutIdleSec=15min

[Install]
WantedBy=remote-fs.target
EOF
  done
  # NFSv3 keeps no lease, and the desktop's sleep guard counts NFSv4 leases
  # to know the laptop is using a share. This small read-only v4.1 mount
  # holds one for as long as a share is mounted. omarchy-nas-prewarm also
  # reads Steam's manifests through it: it caches attributes for seconds,
  # not an hour, so a game updated on the desktop shows here right away.
  put "$unit_dir/$lease_unit" 644 <<EOF
[Unit]
Description=Hold an NFSv4 lease on the desktop while its games are mounted
ConditionPathExists=!$travel_flag
Wants=network-online.target
After=network-online.target
StopWhenUnneeded=yes

[Mount]
What=$nas_server:$nas_root/SteamLibrary
Where=$lease_dir
Type=nfs4
Options=nfsvers=4.1,proto=tcp,ro,soft,timeo=50,retrans=2,noatime,_netdev
TimeoutSec=20
EOF
  # MediaTek MT7921/MT7922 cards also obey a country table in their firmware
  # (CLC). It held the laptop to 80 MHz on a channel the router and the
  # desktop use at 160 MHz. Without it the kernel's regulatory rules apply
  # and the card links at 160 MHz: reads from the share went from 50-55 MB/s
  # to ~70 MB/s. Applied on the next driver load, so install never drops Wi-Fi.
  if [[ -d $mt7921_dir ]]; then
    put "$wifi_conf" 644 <<<"options mt7921_common disable_clc=1"
    [[ $(cat "$mt7921_dir/parameters/disable_clc" 2>/dev/null) == Y ]] \
      || say "Wi-Fi links at 160 MHz after a reboot"
  fi
  # Keep file metadata over file data when memory fills. A song scan that
  # read 22 GB from the share evicted 190k of YARG's 510k cached entries, and
  # each one costs a round trip to fetch again, while dropped data comes back
  # from FS-Cache on the SSD. The default (100) weighs both the same.
  put "$sysctl_conf" 644 <<EOF
# Managed by omarchy-gaming-setup components/nas: keep the games share's
# metadata (one Wi-Fi round trip each to refetch) over page cache (FS-Cache).
vm.vfs_cache_pressure = $vfs_cache_pressure
EOF
  [[ -n $rootfs ]] || as_root sysctl -q --load "$sysctl_conf" || say "could not apply $sysctl_conf"
  install_local_tools
  [[ $local_prefixes == true ]] && install_local_prefixes
  install_offline_root
  [[ " ${nas_shares[*]} " == *" Emulation "* ]] && install_live_saves
  put "$bin_dir/omarchy-nas-prewarm" 755 <"$component_dir/omarchy-nas-prewarm"
  put "$bin_dir/omarchy-nas-bench" 755 <"$component_dir/omarchy-nas-bench"
  as_root "$systemctl_cmd" daemon-reload
  # A user service, not root: the kernel ignores cached permission answers
  # for a process that logged in after they were cached, so the prewarm must
  # share the login of the session Steam runs in (see omarchy-nas-prewarm).
  mkdir -p -- "$user_unit_dir" && cp -- "$component_dir/omarchy-nas-prewarm.service" "$user_unit_dir/" \
    || die "cannot write $user_unit_dir/omarchy-nas-prewarm.service"
  "$systemctl_cmd" --user daemon-reload || true
  "$systemctl_cmd" --user enable omarchy-nas-prewarm.service >/dev/null 2>&1
  "$systemctl_cmd" --user restart omarchy-nas-prewarm.service || say "omarchy-nas-prewarm did not start; see journalctl --user -u omarchy-nas-prewarm"
  enable_now "$(mount_unit_name "$cache_dir" .mount)" cachefilesd.service
  for share in "${nas_shares[@]}"; do
    enable_now "$(mount_unit_name "$nas_root/$share" .automount)"
  done
  if [[ " ${nas_shares[*]} " == *" Emulation "* ]]; then
    local dir
    for dir in "${live_dirs[@]}"; do
      as_root "$systemctl_cmd" enable "$(mount_unit_name "$nas_root/Emulation/$dir" .mount)" >/dev/null 2>&1
      as_root "$systemctl_cmd" start "$(mount_unit_name "$nas_root/Emulation/$dir" .mount)" || say "could not mount the emulator $dir yet"
    done
  fi
  local tool
  for tool in "${local_tools[@]}"; do
    [[ -d $tools_dir/$tool ]] || continue
    as_root "$systemctl_cmd" enable "$(mount_unit_name "$steam_common/$tool" .mount)" >/dev/null 2>&1
    as_root "$systemctl_cmd" start "$(mount_unit_name "$steam_common/$tool" .mount)" || say "could not mount the local $tool yet"
  done
  if [[ $local_prefixes == true ]]; then
    as_root "$systemctl_cmd" enable omarchy-nas-prefixes.service >/dev/null 2>&1
    enable_now omarchy-nas-prefixes-sync.timer
    as_root "$systemctl_cmd" start --no-block omarchy-nas-prefixes.service || say "omarchy-nas-prefixes did not start; see journalctl -u omarchy-nas-prefixes"
  fi

  for share in "${sync_shares[@]}"; do
    [[ " ${nas_shares[*]} " == *" $share "* ]] || continue
    as_root "$systemctl_cmd" enable "$(mount_unit_name "/run/omarchy-nas/sync/$share" .mount)" >/dev/null 2>&1
    as_root "$systemctl_cmd" start "$(mount_unit_name "/run/omarchy-nas/sync/$share" .mount)" || say "could not mount the sync's view of $share yet"
  done
  as_root "$systemctl_cmd" enable omarchy-nas-offline-binds.service >/dev/null 2>&1
  enable_now omarchy-nas-cache-space.timer
  install_offline_service

  set_ini "$netdata_dir/stream.conf" \
    stream enabled yes \
    stream destination "${nas_server}:19999" \
    stream "api key" "$key"
  netdata_common
  enable_now netdata.service
  as_root "$systemctl_cmd" restart netdata.service || true
  install_statfs_cache
  install_bar_plugin
  install_steam_sync pull
  add_files_bookmark
  say "Client ready: the games mount on first use under $nas_root"
}

check_client() {
  local failures=0 share path unit
  ok() { say "OK   nas: $*"; }
  fail() { say "FAIL nas: $*"; failures=$((failures + 1)); }
  check_link
  [[ -e $cache_image ]] && ok "cache image $(du -h --apparent-size "$cache_image" | cut -f1)" || fail "no cache image (run install)"
  for unit in "$(mount_unit_name "$cache_dir" .mount)" cachefilesd.service netdata.service; do
    "$systemctl_cmd" is-active --quiet "$unit" && ok "$unit running" || fail "$unit not running"
  done
  for share in "${nas_shares[@]}"; do
    path=$nas_root/$share
    unit=$(mount_unit_name "$path" .automount)
    "$systemctl_cmd" is-active --quiet "$unit" && ok "$path mounts on demand" || fail "$unit not active"
  done
  local tool
  for tool in "${local_tools[@]}"; do
    [[ -d $tools_dir/$tool ]] || continue
    "$systemctl_cmd" is-enabled --quiet "$(mount_unit_name "$steam_common/$tool" .mount)" \
      && ok "local $tool bound over the shared copy" || fail "local $tool mount not enabled"
  done
  if [[ " ${nas_shares[*]} " == *" Emulation "* ]]; then
    local dir
    for dir in "${live_dirs[@]}"; do
      "$systemctl_cmd" is-enabled --quiet "$(mount_unit_name "$nas_root/Emulation/$dir" .mount)" \
        && ok "emulator $dir read fresh from the desktop" || fail "emulator $dir mount not enabled (run install)"
    done
  fi
  if [[ $local_prefixes == true ]]; then
    "$systemctl_cmd" is-enabled --quiet omarchy-nas-prefixes.service \
      && "$systemctl_cmd" is-active --quiet omarchy-nas-prefixes-sync.timer \
      && ok "game prefixes run from the laptop and sync to the desktop" \
      || fail "omarchy-nas-prefixes service or its sync timer is not set up"
  fi
  same "$component_dir/omarchy-nas-prewarm" "$bin_dir/omarchy-nas-prewarm" \
    && "$systemctl_cmd" --user is-active --quiet omarchy-nas-prewarm.service \
    && ok "games' file metadata prewarmed as they start" || fail "omarchy-nas-prewarm missing, outdated or not running"
  if [[ -d $mt7921_dir ]]; then
    [[ $(cat "$mt7921_dir/parameters/disable_clc" 2>/dev/null) == Y ]] \
      && ok "Wi-Fi card free to link at 160 MHz" || fail "Wi-Fi card on its firmware country table (run install, then reboot)"
  fi
  [[ $(cat "${rootfs:-}/proc/sys/vm/vfs_cache_pressure" 2>/dev/null) == "$vfs_cache_pressure" ]] \
    && ok "file metadata kept over file data (vfs_cache_pressure $vfs_cache_pressure)" \
    || fail "vm.vfs_cache_pressure is not $vfs_cache_pressure (run install)"
  [[ -f $statfs_lib ]] && ok "free-space cache built ($statfs_lib)" || fail "free-space cache missing (run install)"
  [[ -f $statfs_lib32 ]] && ok "32-bit free-space cache built ($statfs_lib32)" || fail "32-bit free-space cache missing (run install)"
  check_bar_plugin
  check_steam_sync pull
  check_offline
  [[ $(readlink -- "$home_link") == "$nas_root" ]] && grep -q "^file://$home_link " "$bookmarks_file" 2>/dev/null \
    && ok "Files shows $home_link (Home and sidebar)" || fail "$home_link link or Files bookmark missing"
  grep -q "destination = ${nas_server}:19999" "$netdata_dir/stream.conf" 2>/dev/null \
    && ok "Netdata streams to $nas_server" || fail "Netdata does not stream to $nas_server"
  if ((!skip_live)); then
    if timeout 25 ls "$nas_root/${nas_shares[0]}" >/dev/null 2>&1; then
      ok "$nas_root/${nas_shares[0]} readable from $nas_server"
      grep -q 'fsc' <(findmnt -no OPTIONS "$nas_root/${nas_shares[0]}") && ok "mounted with the local cache (fsc)" \
        || fail "mounted without fsc"
    else
      fail "$nas_root/${nas_shares[0]} not reachable (is the desktop on and awake?)"
    fi
  fi
  return "$failures"
}

# ------------------------------------------------------------------ main ----

case "$role:$action" in
  server:install) install_server ;;
  server:check) check_server ;;
  server:stream-key)
    key=$(stream_key)
    [[ -n $key ]] || die "no stream key yet (run install)"
    say "$key"
    ;;
  server:dry-run)
    say "Install nfs-utils and netdata; export ${nas_shares[*]} under $nas_root to $nas_client (NFSv3 for games, mountd on 20048)"
    say "Open TCP 2049, 20048 and 19999 to $nas_lan in ufw; block sleep while the laptop has a share mounted"
    say "Netdata: local only (no Cloud), accepts the laptop's stream"
    say "Export the Steam setup (games, Proton choices, launch options, shortcuts) into the share every 5 min"
    ;;
  server:uninstall)
    as_root "$systemctl_cmd" disable --now omarchy-nas-allow.timer omarchy-nas-sleep-guard.service 2>/dev/null
    as_root rm -f -- "$exports_file" "$link_exports" "$link_conf" "$link_script" "$nfs_conf" "$bin_dir/omarchy-nas-allow" "$bin_dir/omarchy-nas-sleep-guard" \
      "$unit_dir/omarchy-nas-allow.service" "$unit_dir/omarchy-nas-allow.timer" "$unit_dir/omarchy-nas-sleep-guard.service"
    as_root exportfs -ra 2>/dev/null
    "$systemctl_cmd" --user disable --now omarchy-nas-steam-export.timer omarchy-nas-offline.service 2>/dev/null
    rm -f -- "$user_unit_dir/omarchy-nas-offline.service"
    as_root rm -f -- "$bin_dir/omarchy-nas-offline" "$lib_dir/omarchy_nas_sync.py"
    rm -f -- "$user_unit_dir/omarchy-nas-steam-export.service" "$user_unit_dir/omarchy-nas-steam-export.timer"
    say "Stopped sharing. nfs-server, Netdata and the ufw rules stay; remove them by hand if wanted"
    ;;
  client:install) install_client ;;
  client:check) check_client ;;
  client:dry-run)
    say "Install nfs-utils, netdata and cachefilesd (AUR); create a ${cache_gb}G cache image"
    say "Mount ${nas_shares[*]} from $nas_server on demand at $nas_root (NFSv3, hard, fsc, attributes cached 1 h; a v4.1 lease mount for the sleep guard)"
    say "Prewarm each game's file metadata as it starts (omarchy-nas-prewarm)"
    say "Keep file metadata over file data in memory (vm.vfs_cache_pressure=$vfs_cache_pressure)"
    [[ -d $mt7921_dir ]] && say "Let the MediaTek Wi-Fi card link at 160 MHz (mt7921_common disable_clc=1, next boot)"
    say "Netdata streams to $nas_server"
    say "Games share widget: download games for a trip, travel mode, sync back home; the cache takes only what it holds"
    say "Pull the desktop's Steam setup when it changes (new games, shortcuts, launch options), every 5 min"
    ;;
  client:uninstall)
    if "$systemctl_cmd" is-active --quiet omarchy-nas-travel.service && ((!skip_live)); then
      die "travel mode is on: turn it off at home first, so the trip's changes reach the desktop"
    fi
    "$systemctl_cmd" --user disable --now omarchy-nas-offline.service 2>/dev/null
    rm -f -- "$user_unit_dir/omarchy-nas-offline.service"
    as_root "$systemctl_cmd" disable --now omarchy-nas-cache-space.timer omarchy-nas-offline-binds.service 2>/dev/null
    for name in "${sync_shares[@]}"; do
      name=$(mount_unit_name "/run/omarchy-nas/sync/$name" .mount)
      as_root "$systemctl_cmd" disable --now "$name" 2>/dev/null
      as_root rm -f -- "$unit_dir/$name"
    done
    as_root rm -f -- "$bin_dir/omarchy-nas-offline" "$bin_dir/omarchy-nas-offline-root" "$lib_dir/omarchy_nas_sync.py" \
      "$polkit_rule" "${offline_units[@]/#/$unit_dir/}"
    say "Downloaded games stay in ~/.local/share/omarchy-nas/offline"
    as_root "$systemctl_cmd" disable --now omarchy-nas-prefixes-sync.timer omarchy-nas-prefixes.service 2>/dev/null
    "$systemctl_cmd" --user disable --now omarchy-nas-prewarm.service 2>/dev/null
    rm -f -- "$user_unit_dir/omarchy-nas-prewarm.service"
    as_root rm -f -- "$bin_dir/omarchy-nas-prewarm" "$bin_dir/omarchy-nas-bench"
    "$systemctl_cmd" --user disable --now omarchy-nas-steam-pull.timer 2>/dev/null
    rm -f -- "$user_unit_dir/omarchy-nas-steam-pull.service" "$user_unit_dir/omarchy-nas-steam-pull.timer"
    as_root "$systemctl_cmd" stop "$(mount_unit_name /run/omarchy-nas/compatdata .mount)" 2>/dev/null
    as_root rm -f -- "$unit_dir/$(mount_unit_name /run/omarchy-nas/compatdata .mount)"
    as_root rm -f -- "$bin_dir/omarchy-nas-prefixes" "$unit_dir/omarchy-nas-prefixes.service" \
      "$unit_dir/omarchy-nas-prefixes-sync.service" "$unit_dir/omarchy-nas-prefixes-sync.timer"
    for name in "${live_dirs[@]}"; do
      name=$(mount_unit_name "$nas_root/Emulation/$name" .mount)
      as_root "$systemctl_cmd" disable --now "$name" 2>/dev/null
      as_root rm -f -- "$unit_dir/$name"
    done
    for share in "${nas_shares[@]}"; do
      name=$(mount_unit_name "$nas_root/$share" "")
      as_root "$systemctl_cmd" disable --now "$name.automount" 2>/dev/null
      as_root "$systemctl_cmd" stop "$name.mount" 2>/dev/null
      as_root rm -f -- "$unit_dir/$name.automount" "$unit_dir/$name.mount"
    done
    as_root "$systemctl_cmd" stop "$lease_unit" 2>/dev/null
    as_root rm -f -- "$unit_dir/$lease_unit" "$wifi_conf" "$sysctl_conf" "$link_conf" "$link_script"
    as_root sed -i '/ # omarchy-nas link$/d' "$hosts_file"
    as_root "$systemctl_cmd" daemon-reload
    say "Shares unmounted and removed. The cache image stays at ${cache_image#"$rootfs"}"
    ;;
  *:stream-key) die "stream-key runs on the server" ;;
  *) die "unknown role or action '$role:$action' (role server|client; install|check|dry-run|uninstall)" ;;
esac
