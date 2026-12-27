#!/usr/bin/env bash
# The games share's fixed address: which link carries it, and what install
# writes on each side.
set -euo pipefail
repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
root=$(mktemp -d); trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# ---- omarchy-nas-link, with ip/nmcli/arping faked over plain files
printf '#!/bin/bash\ncat "%s/devices"\n' "$root" >"$root/nmcli"
cat >"$root/ip" <<IP
#!/bin/bash
echo "\$*" >>"$root/calls"
case "\$*" in
  "-o -4 addr show") [[ -s $root/on ]] && echo "2: \$(cat "$root/on")    inet 10.77.0.1/24 scope link x" ;;
  "addr del "*) : >"$root/on" ;;
  "addr replace "*) echo "\$5" >"$root/on" ;;
esac
exit 0
IP
printf '#!/bin/bash\nexit 0\n' >"$root/arping"
chmod +x "$root"/{nmcli,ip,arping}
printf 'LINK_ADDR=10.77.0.1\nLINK_BITS=24\nLINK_NET=10.77.0.0/24\n' >"$root/link.conf"
export OMARCHY_NAS_LINK_CONF="$root/link.conf" OMARCHY_NAS_NMCLI="$root/nmcli" OMARCHY_NAS_IP="$root/ip" OMARCHY_NAS_ARPING="$root/arping"
link() { : >"$root/calls"; "$repo_dir/components/nas/omarchy-nas-link" x "$1" >/dev/null; }
: >"$root/on"
printf 'wlan0:wifi:connected\neth0:ethernet:connected\ndocker0:bridge:connected (externally)\n' >"$root/devices"
link up; [[ $(cat "$root/on") == eth0 ]] || fail "cable not preferred"
link up; ! grep -q replace "$root/calls" || fail "changed the address although it was right"
printf 'wlan0:wifi:connected\neth0:ethernet:unavailable\n' >"$root/devices"
link down; [[ $(cat "$root/on") == wlan0 ]] || fail "did not move to Wi-Fi"
grep -q 'addr del 10.77.0.1/24 dev eth0' "$root/calls" || fail "address left on the cable"
printf 'wlan0:wifi:disconnected\neth0:ethernet:unavailable\n' >"$root/devices"
link down; [[ $(cat "$root/on") == wlan0 ]] || fail "address dropped with no link up"

# ---- install, server and client
bin="$root/bin"; mkdir -p "$bin" "$root/s/games/SteamLibrary" "$root/c/etc"
for cmd in systemctl exportfs pkg; do printf '#!/bin/bash\nexit 0\n' >"$bin/$cmd"; done; chmod +x "$bin"/*
export OMARCHY_NAS_SUDO= OMARCHY_NAS_SYSTEMCTL="$bin/systemctl" OMARCHY_NAS_PKG_ADD="$bin/pkg" OMARCHY_NAS_SKIP_LIVE=1
export OMARCHY_NAS_PLUGIN_DIR="$root/plugin" OMARCHY_NAS_BAR=false OMARCHY_NAS_USER_UNIT_DIR="$root/user-units"
export machine_json="$root/machine.json"
json() { printf '{"role":"%s","nas":{"server":"omarchy-games","client":"lap.local","root":"/games","shares":["SteamLibrary"],"link":{"server":"10.77.0.1","client":"10.77.0.2"}}}' "$1" >"$machine_json"; }
json server
OMARCHY_NAS_ROOTFS="$root/s" "$repo_dir/components/nas/nas.sh" install >"$root/out" || fail "server install: $(cat "$root/out")"
fsid=$(printf /games/SteamLibrary | cksum | awk '{ print $1 % 2147483647 + 1 }')
grep -qx "/games/SteamLibrary 10.77.0.2(rw,sync,no_subtree_check,fsid=$fsid)" "$root/s/etc/exports.d/omarchy-nas-link.exports" || fail "share not exported to the fixed address"
grep -qx 'LINK_ADDR=10.77.0.1' "$root/s/etc/omarchy-nas-link.conf" || fail "server address wrong"
grep -q 'allow streaming from = .*10.77.0.2' "$root/s/etc/netdata/netdata.conf" || fail "Netdata refuses the fixed address"
OMARCHY_NAS_ROOTFS="$root/s" "$repo_dir/components/nas/nas.sh" check >"$root/out" || true
grep -q 'OK.*fixed share address 10.77.0.1' "$root/out" || fail "check misses the address: $(cat "$root/out")"

json client; printf '127.0.0.1 localhost\n' >"$root/c/etc/hosts"
(
  # install_link alone: the rest of the client install builds a cache image.
  export OMARCHY_NAS_ROOTFS="$root/c"
  sed '/^case .*role.*in$/,$d' "$repo_dir/components/nas/nas.sh" >"$root/nas-lib.sh"
  sed -i "s|^component_dir=.*|component_dir='$repo_dir/components/nas'|; s|^repo_dir=.*|repo_dir='$repo_dir'|" "$root/nas-lib.sh"
  set +eu; source "$root/nas-lib.sh"; install_link; install_link
) >/dev/null
[[ $(cat "$root/c/etc/hosts") == $'127.0.0.1 localhost\n10.77.0.1 omarchy-games # omarchy-nas link' ]] || fail "hosts file: $(cat "$root/c/etc/hosts")"
grep -qx 'LINK_ADDR=10.77.0.2' "$root/c/etc/omarchy-nas-link.conf" || fail "client address wrong"
echo "nas link tests passed"
