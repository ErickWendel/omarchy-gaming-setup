#!/usr/bin/env bash
# NAS component: server install into a scratch root, exports follow the
# laptop's mDNS address, the sleep guard blocks sleep only for live clients,
# and module skipping reads config/machine.json.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nas="$repo_dir/components/nas"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

bin="$root/bin"; mkdir -p "$bin"
log="$root/calls"
for cmd in systemctl exportfs pkg; do
  printf '#!/bin/bash\necho "%s $*" >>"%s"\n' "$cmd" "$log" >"$bin/$cmd"
done
# systemctl: everything "active" after install so check can pass.
printf '#!/bin/bash\necho "systemctl $*" >>"%s"\n[[ $1 == is-active ]] && exit 0\nexit 0\n' "$log" >"$bin/systemctl"
chmod +x "$bin"/*

# ---- machine.json helpers
cat >"$root/machine.json" <<'EOF'
{"role": "server", "skip": ["G29 wheel", "Storage"],
 "nas": {"server": "desk.local", "client": "lap.local", "lan": "192.168.0.0/24",
         "root": "/games", "shares": ["SteamLibrary", "Games"], "cache_gb": 10}}
EOF
(
  machine_json="$root/machine.json"
  source "$repo_dir/scripts/lib/machine.sh"
  [[ $(machine_role) == server ]] || fail "role not read"
  module_enabled "G29 wheel" && fail "skipped module reported enabled"
  module_enabled "G923 wheel" || fail "module wrongly skipped"
  [[ $(machine_get nas.shares | wc -l) == 2 ]] || fail "share list not read"
  [[ $(machine_get nas.missing fallback) == fallback ]] || fail "default not used"
)

# ---- server install
mkdir -p "$root/fs/games/SteamLibrary" "$root/fs/games/Games"
export machine_json="$root/machine.json"
export OMARCHY_NAS_ROOTFS="$root/fs" OMARCHY_NAS_SUDO= OMARCHY_NAS_SYSTEMCTL="$bin/systemctl"
export OMARCHY_NAS_PKG_ADD="$bin/pkg" OMARCHY_NAS_SKIP_LIVE=1
export OMARCHY_NAS_PLUGIN_DIR="$root/plugin" OMARCHY_NAS_BAR=false
export OMARCHY_NAS_USER_UNIT_DIR="$root/user-units"
out=$("$nas/nas.sh" install) || fail "server install failed: $out"
conf="$root/fs/etc/omarchy-nas.conf"
grep -qx 'NAS_CLIENT=lap.local' "$conf" || fail "client not in server settings"
grep -qx 'NAS_SHARES="SteamLibrary Games"' "$conf" || fail "shares not in server settings"
key=$(sed -n 's/^NAS_STREAM_KEY=//p' "$conf")
[[ $key =~ ^[0-9a-f-]{36}$ ]] || fail "no stream key generated"
[[ -x $root/fs/usr/local/bin/omarchy-nas-sleep-guard ]] || fail "sleep guard not installed"
grep -qx 'NAS_ROLE=server' "$conf" || fail "role not in server settings"
[[ -f $root/plugin/manifest.json && -x $root/fs/usr/local/bin/omarchy-nas-status ]] || fail "bar plugin or status helper not installed"
"$nas/nas.sh" check >/dev/null || fail "check failed after install: $("$nas/nas.sh" check | grep FAIL)"
grep -q 'enable --now nfs-server.service' "$log" || fail "nfs-server not enabled"
grep -q 'enable --now omarchy-nas-allow.timer omarchy-nas-sleep-guard.service' "$log" || fail "nas units not enabled"
nd="$root/fs/etc/netdata"
grep -qx '    allow dashboard from = localhost 192.168.0.\*' "$nd/netdata.conf" || fail "dashboard not limited to LAN"
grep -qx "\[$key\]" "$nd/stream.conf" || fail "stream key section missing"
grep -qx '    enabled = no' "$root/fs/var/lib/netdata/cloud.d/cloud.conf" || fail "Netdata Cloud not disabled"
grep -qx 'ExecStart=/usr/local/bin/omarchy-nas-steam export' "$root/user-units/omarchy-nas-steam-export.service" || fail "Steam export unit not written"
grep -q 'systemctl --user enable --now omarchy-nas-steam-export.timer' "$log" || fail "Steam export timer not enabled"

# Rerun changes nothing and keeps the key.
: >"$log"
out=$("$nas/nas.sh" install) || fail "second install failed"
[[ $out != *Wrote* ]] || fail "second install rewrote files: $out"
[[ $(sed -n 's/^NAS_STREAM_KEY=//p' "$conf") == "$key" ]] || fail "stream key changed on rerun"
[[ $("$nas/nas.sh" stream-key) == "$key" ]] || fail "stream-key prints another key"

# set_ini keeps existing content and replaces commented defaults.
printf '[global]\n    run as user = netdata\n[web]\n    # bind to = localhost\n' >"$nd/netdata.conf"
"$nas/nas.sh" install >/dev/null || fail "install over packaged netdata.conf failed"
grep -qx '    run as user = netdata' "$nd/netdata.conf" || fail "existing setting lost"
grep -qx '    bind to = \*' "$nd/netdata.conf" || fail "commented default not replaced"
[[ $(grep -c 'bind to' "$nd/netdata.conf") == 1 ]] || fail "duplicate bind to"

# ---- omarchy-nas-allow
resolver="$bin/resolve"
exports="$root/fs/etc/exports.d/omarchy-nas.exports"
export OMARCHY_NAS_CONF="$conf" OMARCHY_NAS_EXPORTS="$exports" OMARCHY_NAS_RESOLVE="$resolver" \
  OMARCHY_NAS_EXPORTFS="$bin/exportfs"
printf '#!/bin/bash\nexit 1\n' >"$resolver"; chmod +x "$resolver"
"$nas/omarchy-nas-allow" >/dev/null || fail "allow failed while laptop is off"
[[ ! -e $exports ]] || fail "exports written without an address"
printf '#!/bin/bash\nprintf "lap.local\\t192.168.0.42\\n"\n' >"$resolver"
: >"$log"
"$nas/omarchy-nas-allow" >/dev/null || fail "allow failed"
grep -q '^/games/SteamLibrary 192.168.0.42(rw,sync,no_subtree_check,fsid=[0-9]*)$' "$exports" || fail "SteamLibrary export wrong: $(cat "$exports")"
grep -q '^/games/Games 192.168.0.42(' "$exports" || fail "Games export missing"
[[ $(grep -o 'fsid=[0-9]*' "$exports" | sort -u | wc -l) == 2 ]] || fail "fsids not distinct"
grep -q 'exportfs -ra' "$log" || fail "exportfs not run"
: >"$log"
"$nas/omarchy-nas-allow" >/dev/null
grep -q exportfs "$log" && fail "exportfs rerun without an address change"
printf '#!/bin/bash\nprintf "lap.local\\t192.168.0.43\\n"\n' >"$resolver"
"$nas/omarchy-nas-allow" >/dev/null
grep -q '192.168.0.43(' "$exports" || fail "exports did not follow the new address"
printf '#!/bin/bash\nprintf "lap.local\\t192.168.0.43\\nlap.local\\t192.168.0.91\\n"\n' >"$resolver"
"$nas/omarchy-nas-allow" >/dev/null
grep -q '^/games/Games 192.168.0.43(.*) 192.168.0.91(' "$exports" || fail "exports do not allow every laptop address"

# ---- sleep guard
clients="$root/clients"; status="$root/status.json"
printf '#!/bin/bash\necho "inhibit $*" >>"%s"\nexec "${@: -2}"\n' "$log" >"$bin/inhibit"; chmod +x "$bin/inhibit"
export OMARCHY_NAS_CLIENTS_DIR="$clients" OMARCHY_NAS_STATUS="$status" OMARCHY_NAS_INHIBIT="$bin/inhibit"
mkdir -p "$clients/1" "$clients/2"
printf 'clientid: 0x1\naddress: "192.168.0.43:812"\nstatus: courtesy\nname: "Linux NFSv4.2 lap"\n' >"$clients/1/info"
: >"$log"
"$nas/omarchy-nas-sleep-guard" --once >/dev/null
grep -q inhibit "$log" && fail "courtesy (suspended) client blocked sleep"
python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s["clients"]==[] and not s["sleep_blocked"]' "$status" \
  || fail "status wrong with no live client"
printf 'clientid: 0x2\naddress: "192.168.0.43:813"\nstatus: confirmed\nname: "Linux NFSv4.2 lap"\n' >"$clients/2/info"
"$nas/omarchy-nas-sleep-guard" --once >/dev/null
grep -q 'inhibit --what=sleep --mode=block' "$log" || fail "live client did not block sleep"
python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s["sleep_blocked"] and s["clients"][0]=={"address":"192.168.0.43","name":"Linux NFSv4.2 lap"}, s' "$status" \
  || fail "status wrong with a live client: $(cat "$status")"

# ---- status helper
printf 'device desk.local:/games/Games mounted on /games/Games with fstype nfs4 statvers=1.1\n\tbytes:\t10 0 0 0 1000 24 0 0\ndevice /dev/x mounted on / with fstype btrfs\n' >"$root/mountstats"
printf 'NAS_ROLE=client\nNAS_SERVER=desk.local\nNAS_ROOT=/games\n' >"$root/client.conf"
export XDG_RUNTIME_DIR="$root"
st=$(OMARCHY_NAS_CONF="$root/client.conf" OMARCHY_NAS_MOUNTSTATS="$root/mountstats" OMARCHY_NAS_CACHE_DIR="$root" "$nas/omarchy-nas-status")
python3 -c 'import json,sys; s=json.loads(sys.argv[1]); assert s["role"]=="client" and s["state"]=="mounted" and s["mounted"]==["Games"] and s["dashboard"]=="http://desk.local:19999", s' "$st" \
  || fail "client status wrong: $st"
sed -i 's/1000 24/2048000 1048600/' "$root/mountstats"
sleep 0.2
st=$(OMARCHY_NAS_CONF="$root/client.conf" OMARCHY_NAS_MOUNTSTATS="$root/mountstats" OMARCHY_NAS_CACHE_DIR="$root" "$nas/omarchy-nas-status")
python3 -c 'import json,sys; assert json.loads(sys.argv[1])["rate"] > 1000000' "$st" || fail "client rate not computed: $st"
st=$(OMARCHY_NAS_CONF="$conf" "$nas/omarchy-nas-status")
python3 -c 'import json,sys; s=json.loads(sys.argv[1]); assert s["role"]=="server" and s["sleep_blocked"] and s["clients"]==["192.168.0.43"], s' "$st" \
  || fail "server status wrong: $st"

# ---- systemd unit names for the client mounts
src=$(grep '^mount_unit_name()' "$nas/nas.sh")
eval "$src"
[[ $(mount_unit_name /var/cache/fscache .mount) == var-cache-fscache.mount ]] || fail "cache mount unit name"
[[ $(mount_unit_name /wdblack_4TB/SteamLibrary "") == wdblack_4TB-SteamLibrary ]] || fail "share unit base name"
[[ $(mount_unit_name /wdblack_4TB/Games .automount) == wdblack_4TB-Games.automount ]] || fail "automount unit name"

# ---- client role refuses without the desktop's stream key
sed 's/"role": "server"/"role": "client"/' "$root/machine.json" >"$root/client.json"
machine_json="$root/client.json" "$nas/nas.sh" install >/dev/null 2>&1 && fail "client installed without a stream key"
# Not piped to grep -q: it exits at the match, and pipefail then reports SIGPIPE.
out=$(machine_json="$root/client.json" "$nas/nas.sh" dry-run)
[[ $out == *desk.local* ]] || fail "client dry-run does not name the server"

# ---- client install: a sparse cache image, the offline games units
sed -e 's/"role": "server"/"role": "client"/' -e 's/"cache_gb": 10/"cache_gb": 10, "netdata_stream_key": "k"/' "$root/machine.json" >"$root/client2.json"
client() {
  env machine_json="$root/client2.json" OMARCHY_NAS_ROOTFS="$root/cfs" OMARCHY_NAS_AUR_ADD="$bin/pkg" \
    OMARCHY_NAS_USER_UNIT_DIR="$root/cuser" OMARCHY_NAS_PLUGIN_DIR="$root/cplugin" OMARCHY_NAS_BOOKMARKS="$root/cbook" \
    OMARCHY_NAS_HOME_LINK="$root/clink" OMARCHY_NAS_STATFS_LIB="$root/clib/a.so" OMARCHY_NAS_STATFS_LIB32="$root/clib/b.so" \
    OMARCHY_NAS_TOOLS_DIR="$root/ctools" "$nas/nas.sh" "$@"
}
mkdir -p "$root/cfs/var/cache"
out=$(client install 2>&1) || fail "client install failed: $out"
image="$root/cfs/var/cache/omarchy-nas-fscache.img"
[[ $(stat -c %s "$image") == $((10 * 1073741824)) ]] || fail "cache image has the wrong size"
(($(stat -c '%b * %B' "$image") < 1073741824)) || fail "cache image takes its full size on disk"
cunits="$root/cfs/etc/systemd/system"
for unit in omarchy-nas-travel.service omarchy-nas-offline-binds.service omarchy-nas-cache-space.service omarchy-nas-cache-space.timer \
  'run-omarchy\x2dnas-sync-SteamLibrary.mount' 'run-omarchy\x2dnas-sync-Games.mount'; do
  [[ -f $cunits/$unit ]] || fail "$unit not written"
done
for u in omarchy-nas-prefixes.service omarchy-nas-offline-binds.service 'run-omarchy\x2dnas-lease.mount' 'run-omarchy\x2dnas-compatdata.mount' 'run-omarchy\x2dnas-sync-Games.mount'; do
  grep -qF 'ConditionPathExists=!/run/omarchy-nas/travel' "$(find "$root" -type f | grep -F "/$u" | head -1)" || fail "$u would start in travel mode"
done
grep -q 'omarchy-nas-travel.service' "$root/cfs/etc/polkit-1/rules.d/50-omarchy-nas-offline.rules" || fail "polkit rule not written"
[[ -f $root/cfs/usr/local/lib/omarchy-nas/omarchy_nas_sync.py && -f $root/cuser/omarchy-nas-offline.service ]] || fail "offline games service not installed"
out=$(client install 2>&1)
[[ $out != *Wrote* ]] || fail "second client install rewrote files: $out"

# ---- local prefixes: copy, bind, upload while playing, pull desktop changes
pf="$root/prefixes"; marks="$pf/mounts"
lib="$pf/lib/steamapps"; desk="$pf/desktop-compatdata"
mkdir -p "$lib/compatdata/100" "$lib/shadercache/100/nv" "$desk/100/pfx" "$desk/200/pfx"
: >"$lib/appmanifest_100.acf"   # 200 has a prefix but no manifest: not a Steam game here
echo built >"$lib/shadercache/100/nv/cache"; echo old >"$desk/100/pfx/save.dat"; : >"$desk/100/pfx/user.reg"
printf 'NAS_ROOT=%s\nNAS_USER=%s\n' "$pf/root" "$(id -un)" >"$pf/conf"
printf '%s\n' "$desk" >"$marks"
printf '#!/bin/bash\n[[ $1 == --bind ]] && shift; [[ $1 == -- ]] && shift; echo "$2" >>"%s"\n' "$marks" >"$bin/fmount"
printf '#!/bin/bash\n[[ $1 == -l ]] && shift; [[ $1 == -- ]] && shift; grep -vxF "$1" "%s" >"%s.t"; mv "%s.t" "%s"\n' "$marks" "$marks" "$marks" "$marks" >"$bin/fumount"
printf '#!/bin/bash\n[[ $1 == -q ]] && shift; grep -qxF "$1" "%s"\n' "$marks" >"$bin/fmountpoint"
chmod +x "$bin/fmount" "$bin/fumount" "$bin/fmountpoint"
prefixes() {
  OMARCHY_NAS_CONF="$pf/conf" OMARCHY_NAS_LIBRARY="$lib" OMARCHY_NAS_SHARED_VIEW="$desk" \
    OMARCHY_NAS_PREFIX_DIR="$pf/local" OMARCHY_NAS_SHADER_DIR="$pf/shader" OMARCHY_NAS_PREFIX_STATE="$pf/state" \
    OMARCHY_NAS_MOUNT="$bin/fmount" OMARCHY_NAS_UMOUNT="$bin/fumount" OMARCHY_NAS_MOUNTPOINT="$bin/fmountpoint" \
    OMARCHY_NAS_PLAYING_PATTERN="${playing_pattern:-omarchy-nas-test-no-game-$$}" \
    OMARCHY_NAS_AS_USER="" "$nas/omarchy-nas-prefixes" "$@" >/dev/null
}
prefixes start
[[ $(cat "$pf/local/100/pfx/save.dat") == old ]] || fail "prefix not copied to the laptop"
grep -qxF "$lib/compatdata/100" "$marks" || fail "local prefix not bound over the shared path"
grep -qxF "$lib/shadercache/100" "$marks" || fail "local shader cache not bound"
[[ $(cat "$pf/shader/100/nv/cache" 2>/dev/null) == built ]] || fail "existing shader cache not copied"
[[ -e $pf/local/200 ]] && fail "a prefix without a Steam manifest was taken"
sleep 1; echo played >"$pf/local/100/pfx/save.dat"
sleep 30 & game=$!   # a game running: its sleep command line stands in for SteamLaunch
playing_pattern="^sleep 30$" prefixes sync
[[ $(cat "$desk/100/pfx/save.dat") == old ]] || fail "prefix uploaded while a game was running"
kill "$game"; wait "$game" 2>/dev/null || true
prefixes sync
[[ $(cat "$desk/100/pfx/save.dat") == played ]] || fail "laptop changes not uploaded"
echo desktop >"$desk/100/pfx/save.dat"; touch -d "@$(( $(date +%s) + 30 ))" "$desk/100/pfx/user.reg" "$desk/100/pfx/save.dat"
prefixes sync
[[ $(cat "$pf/local/100/pfx/save.dat") == desktop ]] || fail "desktop changes not pulled"
# Played on both sides since the last sync: neither is touched until the user chooses.
sleep 1; echo trip >"$pf/local/100/pfx/save.dat"; touch -d "@$(( $(date +%s) + 60 ))" "$pf/local/100/pfx/save.dat"
echo athome >"$desk/100/pfx/save.dat"; touch -d "@$(( $(date +%s) + 90 ))" "$desk/100/pfx/user.reg" "$desk/100/pfx/save.dat"
prefixes sync; prefixes sync
[[ $(cat "$pf/local/100/pfx/save.dat") == trip && $(cat "$desk/100/pfx/save.dat") == athome ]] || fail "conflicting prefix was merged"
[[ $(wc -w <"$pf/state/100.conflict") == 2 ]] || fail "conflict not recorded with both times"
prefixes stop
grep -qxF "$lib/compatdata/100" "$marks" && fail "prefix still bound after stop"
[[ $(cat "$desk/100/pfx/save.dat") == athome ]] || fail "conflicting prefix uploaded at stop"
prefixes start
[[ $(cat "$pf/local/100/pfx/save.dat") == trip ]] || fail "conflicting prefix replaced at start"
grep -qxF "$lib/compatdata/100" "$marks" || fail "conflicting prefix not playable on the laptop"
prefixes stop
rm "$pf/state/100.conflict"
# First played in travel mode: the prefix exists only on the laptop.
mkdir -p "$pf/local/"{300,400,500}/pfx "$desk/400/pfx"; echo new >"$pf/local/300/pfx/save.dat"
for id in 300 400 500; do : >"$pf/local/$id/pfx/user.reg"; : >"$lib/appmanifest_$id.acf"; done
echo pc >"$desk/400/pfx/save.dat"; : >"$desk/400/pfx/user.reg"; echo trip >"$pf/local/400/pfx/save.dat"
: >"$pf/state/500.synced"   # synced before and gone from the desktop: deleted there
prefixes start
[[ $(cat "$desk/300/pfx/save.dat") == new && -e $pf/state/300.synced ]] || fail "prefix made on a trip did not reach the desktop"
grep -qxF "$lib/compatdata/300" "$marks" || fail "prefix made on a trip not bound at home"
prefixes sync
[[ -e $pf/state/400.conflict && $(cat "$pf/local/400/pfx/save.dat") == trip && $(cat "$desk/400/pfx/save.dat") == pc ]] \
  || fail "two first prefixes were merged"
[[ ! -e $desk/500 && -z $(find "$desk" -name '*.new') ]] || fail "a deleted prefix came back, or a part was left"
prefixes stop

# ---- offline games: real bind mounts, in a mount namespace of its own
ns="$root/ns"; apps=SteamLibrary/steamapps
mkdir -p "$ns/games/$apps/common/"{Ten,Runtime} "$ns/games/$apps/"{compatdata,shadercache} "$ns/games/Games/Mod" "$ns/games/Emulation" \
  "$ns/data/offline/$apps/common/"{Ten,Runtime} "$ns/data/offline/$apps/"{compatdata,shadercache} "$ns/data/offline/Games/Mod" \
  "$ns/data/compatdata/10" "$ns/data/shadercache" "$ns/data/steam-tools/Runtime" "$ns/state" "$ns/secret"
echo pc >"$ns/games/$apps/common/Ten/f"; echo laptop >"$ns/data/offline/$apps/common/Ten/f"
echo pc >"$ns/games/Games/Mod/f"; echo laptop >"$ns/data/offline/Games/Mod/f"
echo save >"$ns/data/compatdata/10/f"; echo tool >"$ns/data/steam-tools/Runtime/f"
ln -s "$ns/secret" "$ns/data/offline/Games/Link"; mkdir "$ns/games/Games/Link"
printf 'NAS_ROLE=client\nNAS_SERVER=\nNAS_ROOT=%s\nNAS_SHARES="SteamLibrary Games Emulation"\nNAS_USER=root\n' "$ns/games" >"$ns/conf"
cat >"$ns/run" <<EOF
set -euo pipefail
export PATH="$bin:\$PATH" OMARCHY_NAS_CONF="$ns/conf" OMARCHY_NAS_DATA="$ns/data" OMARCHY_NAS_OFFLINE_STATE="$ns/state" OMARCHY_NAS_TRAVEL_FLAG="$ns/run-flag/travel"
is() { [[ \$(cat "$ns/games/\$1") == "\$2" ]] || { echo "\$1 is not the \$2's (\$3)"; exit 1; }; }
h="$nas/omarchy-nas-offline-root"
printf '%s\n' "$apps/common/Ten" Games/Link Games/../../secret /etc Games >"$ns/state/binds"
"\$h" binds; is $apps/common/Ten/f laptop bound; is Games/Mod/f pc "not listed"
! grep -qE "$ns/(secret|games/Games/Link)" /proc/self/mountinfo || { echo "a link or an outside path was mounted"; exit 1; }
"\$h" binds; [[ \$(grep -c "common/Ten " /proc/self/mountinfo) == 1 ]] || { echo "bound twice"; exit 1; }
mount --bind "$ns/data/steam-tools/Runtime" "$ns/games/$apps/common/Runtime"
: >"$ns/state/binds"; "\$h" binds; is $apps/common/Runtime/f tool "at home"; is $apps/common/Ten/f pc unbound
umount "$ns/games/$apps/common/Runtime"
"\$h" travel-on; ! grep -q " $ns/data/offline/" <(cut -d" " -f5- /proc/self/mountinfo | sed 's/^/ /') || { echo "mounts leak into the store"; exit 1; }; [[ -e $ns/run-flag/travel ]] || { echo "no travel flag"; exit 1; }
is $apps/common/Ten/f laptop travel; is Games/Mod/f laptop travel; is $apps/compatdata/10/f save travel; is $apps/common/Runtime/f tool travel
"\$h" travel-off; [[ ! -e $ns/run-flag/travel ]] || { echo "travel flag left behind"; exit 1; }
is $apps/common/Ten/f pc home; is Games/Mod/f pc home
! grep -q "$ns/games" /proc/self/mountinfo || { echo "mounts left behind"; exit 1; }
EOF
if unshare -rm true 2>/dev/null; then
  out=$(unshare -rm bash "$ns/run" 2>&1) || fail "offline mounts: $out"
else
  echo "SKIP: no user namespaces for the offline mounts test"
fi

# ---- free-space cache: builds, and answers like the real call
if command -v cc >/dev/null; then
  cc -O2 -shared -fPIC -o "$root/libstatfs-cache.so" "$nas/statfs-cache.c" -ldl || fail "statfs-cache.c does not build"
  want=$(stat -f -c '%b %S %T' "$root")
  got=$(LD_PRELOAD="$root/libstatfs-cache.so" stat -f -c '%b %S %T' "$root")
  [[ $got == "$want" ]] || fail "free-space cache changed the answer ($got vs $want)"
  python3 -c 'import os,sys; [os.statvfs(sys.argv[1]) for _ in range(50)]' "$root" \
    || fail "statvfs through the cache failed"
  # 32-bit games need a 32-bit copy; it must build and answer the same.
  if echo 'int main(void){return 0;}' | cc -m32 -x c -o "$root/t32" - 2>/dev/null; then
    cc -O2 -shared -fPIC -m32 -o "$root/libstatfs-cache32.so" "$nas/statfs-cache.c" -ldl || fail "statfs-cache.c does not build 32-bit"
    file -b "$root/libstatfs-cache32.so" | grep -q 'ELF 32-bit' || fail "32-bit free-space cache is not 32-bit"
    cat >"$root/sv32.c" <<'C'
#define _FILE_OFFSET_BITS 64
#include <stdio.h>
#include <sys/statvfs.h>
#include <sys/vfs.h>
int main(int c, char **v) { struct statvfs a; struct statfs b;
  if (statvfs(v[1], &a) || statfs(v[1], &b)) return 1;
  printf("%llu %llu\n", (unsigned long long)a.f_blocks, (unsigned long long)b.f_blocks); return 0; }
C
    cc -m32 -o "$root/sv32" "$root/sv32.c" || fail "32-bit test program does not build"
    [[ $(LD_PRELOAD="$root/libstatfs-cache32.so" "$root/sv32" "$root") == "$("$root/sv32" "$root")" ]] \
      || fail "32-bit free-space cache changed the answer"
  else
    echo "SKIP: no 32-bit toolchain (lib32-glibc)"
  fi
fi

# ---- warm: finds a game by id or name and reads it
wl="$root/warm/steamapps"; mkdir -p "$wl/common/Some Game/data"
printf '"AppState"\n{\n\t"name"\t\t"Some Game"\n\t"installdir"\t\t"Some Game"\n}\n' >"$wl/appmanifest_42.acf"
head -c 3000 /dev/zero >"$wl/common/Some Game/data/a.pak"; : >"$wl/common/Some Game/b.ini"
warm() { OMARCHY_NAS_CONF=/dev/null OMARCHY_NAS_LIBRARY="$wl" OMARCHY_NAS_CACHE_DIR="$root" "$nas/omarchy-nas-warm" "$@"; }
warm 42 --max-gb 1 | grep -q "Warmed 2 files" || fail "warm by app id"
warm "some game" --max-gb 1 | grep -q "Warmed 2 files" || fail "warm by name"
warm "no such game" --max-gb 1 2>/dev/null && fail "warm accepted an unknown game"

# ---- Steam setup: the desktop exports into the share, the laptop applies it
st="$root/steamsync"; lib="$st/share/SteamLibrary"
desk="$st/desk"; lap="$st/lap"; U=111
mkdir -p "$lib/steamapps" "$desk/steamapps" "$desk/config" "$desk/userdata/$U/config/grid" "$desk/compatibilitytools.d/GE-Proton/files" \
  "$lap/steamapps" "$lap/config" "$lap/userdata/$U/config"
echo proton >"$desk/compatibilitytools.d/GE-Proton/proton"; echo art >"$desk/userdata/$U/config/grid/1_p.png"
printf '"AppState"\n{\n\t"appid"\t\t"10"\n\t"name"\t\t"Old Game"\n\t"SizeOnDisk"\t\t"1"\n}\n' >"$lib/steamapps/appmanifest_10.acf"
printf '"AppState"\n{\n\t"appid"\t\t"20"\n\t"name"\t\t"New Game"\n\t"SizeOnDisk"\t\t"2"\n}\n' >"$lib/steamapps/appmanifest_20.acf"
python3 - "$desk" "$lap" "$lib" "$U" <<'PY'
import sys, vdf
desk, lap, lib, u = sys.argv[1:]
vdf.dump({"libraryfolders": {"0": {"path": "/home/x/.local/share/Steam", "apps": {}},
                             "1": {"path": lib, "contentid": "9", "apps": {"10": "1"}}}},  # stale: 20 is installed
         open(f"{desk}/steamapps/libraryfolders.vdf", "w"))
vdf.dump({"InstallConfigStore": {"Software": {"Valve": {"Steam": {"CompatToolMapping": {"10": {"name": "GE-Proton", "config": "", "priority": "250"}}}}}}},
         open(f"{desk}/config/config.vdf", "w"))
vdf.dump({"UserLocalConfigStore": {"Software": {"Valve": {"Steam": {"apps": {"10": {"LaunchOptions": 'DXVK_FILTER_DEVICE_NAME="RTX 5070" %command%'}}}}}}},
         open(f"{desk}/userdata/{u}/config/localconfig.vdf", "w"))
vdf.binary_dump({"shortcuts": {"0": {"appid": 5, "AppName": "Mod", "Exe": f'"{lib}/../Games/m.exe"', "LaunchOptions": ""},
                               # set before the 32-bit build: gains the 32-bit path
                               "1": {"appid": 6, "AppName": "Old32", "Exe": f'"{lib}/../Games/o.exe"',
                                     "LaunchOptions": 'LD_PRELOAD="$LD_PRELOAD:$HOME/.local/lib/omarchy-nas/libstatfs-cache.so" w %command%'}}},
                open(f"{desk}/userdata/{u}/config/shortcuts.vdf", "wb"))
# The laptop: its own library, one shortcut of its own, one the desktop dropped.
vdf.dump({"libraryfolders": {"0": {"path": "/home/x/.local/share/Steam", "apps": {}},
                             "1": {"path": lib, "apps": {"10": "1"}}}}, open(f"{lap}/steamapps/libraryfolders.vdf", "w"))
vdf.dump({"InstallConfigStore": {"Software": {"Valve": {"Steam": {}}}}}, open(f"{lap}/config/config.vdf", "w"))
vdf.dump({"UserLocalConfigStore": {"Software": {"Valve": {"Steam": {"apps": {"30": {"LaunchOptions": "-x"}}}}}}},
         open(f"{lap}/userdata/{u}/config/localconfig.vdf", "w"))
vdf.binary_dump({"shortcuts": {"0": {"appid": 7, "AppName": "Laptop only", "Exe": "/bin/true"},
                               "1": {"appid": 8, "AppName": "Dropped", "Exe": "/bin/true"}}},
                open(f"{lap}/userdata/{u}/config/shortcuts.vdf", "wb"))
PY
echo '{"desktop_shortcuts": [8]}' >"$st/applied-seed"
# App-launcher entries: the desktop's for games 10 and 20 plus one unshared
# game; the laptop already has its own entry for game 10.
da="$st/desk-apps"; la="$st/lap-apps"
mkdir -p "$da/applications" "$da/icons/hicolor/32x32/apps" "$la/applications"
printf '[Desktop Entry]\nName=Game Ten\nExec=steam steam://rungameid/10\n' >"$da/applications/Game Ten.desktop"
printf '[Desktop Entry]\nName=New Game\nExec=steam steam://rungameid/20\nIcon=steam_icon_20\n' >"$da/applications/New Game.desktop"
printf '[Desktop Entry]\nName=Other\nExec=steam steam://rungameid/200\n' >"$da/applications/Other.desktop"
echo icon >"$da/icons/hicolor/32x32/apps/steam_icon_20.png"
echo mine >"$la/applications/Game Ten.desktop"
sync_env() { env OMARCHY_NAS_CONF=/dev/null OMARCHY_NAS_STEAM_LIBRARY="$lib" OMARCHY_NAS_STEAM_PROCESS="x^" \
  OMARCHY_NAS_GAME_PATTERN="x^" OMARCHY_NAS_STEAM_STATE="$st/state" "$@"; }
sync_env STEAM_ROOT="$desk" OMARCHY_NAS_APPS_DIR="$da" "$nas/omarchy-nas-steam" export | grep -q "exported" || fail "steam export"
sync_env STEAM_ROOT="$desk" OMARCHY_NAS_APPS_DIR="$da" "$nas/omarchy-nas-steam" export | grep -q "unchanged" || fail "unchanged export rewrote the stamp"
mkdir -p "$st/state"; cp "$st/applied-seed" "$st/state/applied.json"
out=$(sync_env STEAM_ROOT="$lap" OMARCHY_NAS_APPS_DIR="$la" "$nas/omarchy-nas-steam" pull) || fail "steam pull: $out"
[[ $out == *"1 new"* ]] || fail "new game not reported: $out"
[[ -f $lap/compatibilitytools.d/GE-Proton/proton && -f $lap/userdata/$U/config/grid/1_p.png ]] || fail "Proton build or artwork not copied"
python3 - "$lap" "$lib" "$U" <<'PY' || fail "laptop Steam files wrong"
import sys, vdf
lap, lib, u = sys.argv[1:]
lf = vdf.load(open(f"{lap}/steamapps/libraryfolders.vdf"))["libraryfolders"]
assert next(v for v in lf.values() if v["path"] == lib)["apps"] == {"10": "1", "20": "2"}, lf
assert vdf.load(open(f"{lap}/config/config.vdf"))["InstallConfigStore"]["Software"]["Valve"]["Steam"]["CompatToolMapping"]["10"]["name"] == "GE-Proton"
apps = vdf.load(open(f"{lap}/userdata/{u}/config/localconfig.vdf"))["UserLocalConfigStore"]["Software"]["Valve"]["Steam"]["apps"]
both = '$HOME/.local/lib/omarchy-nas/libstatfs-cache.so:$HOME/.local/lib/omarchy-nas/i386/libstatfs-cache.so'
assert apps["10"]["LaunchOptions"] == f'LD_PRELOAD="$LD_PRELOAD:{both}" DXVK_FILTER_DEVICE_NAME="NVIDIA" %command%', apps["10"]
sc = {s["AppName"]: s.get("LaunchOptions") for s in vdf.binary_load(open(f"{lap}/userdata/{u}/config/shortcuts.vdf", "rb"))["shortcuts"].values()}
assert sc["Mod"] == f'LD_PRELOAD="$LD_PRELOAD:{both}" %command%', sc
assert sc["Old32"] == f'LD_PRELOAD="$LD_PRELOAD:{both}" w %command%', sc
assert apps["20"]["LaunchOptions"].endswith("libstatfs-cache.so\" %command%"), apps["20"]
assert apps["30"]["LaunchOptions"] == "-x"
names = sorted(s["AppName"] for s in vdf.binary_load(open(f"{lap}/userdata/{u}/config/shortcuts.vdf", "rb"))["shortcuts"].values())
assert names == ["Laptop only", "Mod", "Old32"], names
PY
grep -qx 'Exec=steam steam://rungameid/21508390912' "$la/applications/steam-shortcut-5.desktop" || fail "no launcher entry for the desktop's shortcut"
grep -qx 'Name=Laptop only' "$la/applications/steam-shortcut-7.desktop" || fail "no launcher entry for the laptop's shortcut"
[[ -e $la/applications/steam-shortcut-8.desktop ]] && fail "launcher entry for a dropped shortcut"
[[ -f "$la/applications/New Game.desktop" && -f $la/icons/hicolor/32x32/apps/steam_icon_20.png ]] || fail "launcher entry or icon not added"
[[ $(cat "$la/applications/Game Ten.desktop") == mine ]] || fail "laptop's own launcher entry replaced"
[[ -e $la/applications/Other.desktop ]] && fail "launcher entry for an unshared game added"
sync_env STEAM_ROOT="$lap" "$nas/omarchy-nas-steam" pull | grep -q "up to date" || fail "second pull applied again"
sync_env STEAM_ROOT="$lap" OMARCHY_NAS_GAME_PATTERN=. "$nas/omarchy-nas-steam" pull --force | grep -q "game is running" || fail "pull did not wait for a running game"
sync_env STEAM_ROOT="$lap" OMARCHY_NAS_STEAM_PROCESS=bash "$nas/omarchy-nas-steam" apply 2>/dev/null && fail "apply ran with Steam open"
# The desktop uninstalls game 20: its launcher entry leaves the laptop too.
rm "$da/applications/New Game.desktop" "$lib/steamapps/appmanifest_20.acf"
sync_env STEAM_ROOT="$desk" OMARCHY_NAS_APPS_DIR="$da" "$nas/omarchy-nas-steam" export | grep -q "exported" || fail "export after uninstall"
sync_env STEAM_ROOT="$lap" OMARCHY_NAS_APPS_DIR="$la" "$nas/omarchy-nas-steam" pull >/dev/null || fail "pull after uninstall"
[[ -e "$la/applications/New Game.desktop" ]] && fail "launcher entry of an uninstalled game kept"
[[ $(cat "$la/applications/Game Ten.desktop") == mine ]] || fail "laptop's own launcher entry removed"

echo "nas tests passed"
