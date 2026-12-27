#!/usr/bin/env bash
set -uo pipefail

# Elgato Key Light control for the Omarchy bar, including the Key Light Air
# MK.2 whose firmware only speaks a mutual-TLS WebSocket (see README.md).
#
# Older Key Lights (plain HTTP) are driven directly by the third-party
# nille.elgato-keylight bar widget. The MK.2 is reached through a tiny
# localhost bridge (omarchy-elgato-mk2-bridge, a user service) that translates
# the widget's HTTP calls into the MK.2's JSON-RPC-over-mTLS protocol, using a
# client certificate minted from Elgato's own light PKI.
#
#   elgato-mk2.sh install     mint the cert, install the bridge + service,
#                             install/enable the widget, point it at both lights
#   elgato-mk2.sh check       report what is in place
#   elgato-mk2.sh dry-run     describe what install would do

component_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

# Machine-specific values (optional; sane defaults below). setup.sh exports
# these from config/machine.env; standalone runs can export them too.
LISTEN="${ELGATO_MK2_LISTEN:-127.0.0.1:9123}"
MK2_HOST="${ELGATO_MK2_HOST:-}"               # empty => auto-discover via mDNS
APP_ZIP="${ELGATO_MACOS_APP_ZIP:-}"           # empty => download pinned build
HTTP_LIGHTS="${ELGATO_HTTP_LIGHTS:-}"         # empty => auto-discover .local names

plugin_id="nille.elgato-keylight"
plugin_repo="https://github.com/nille/omarchy-elgato-keylight"
certs_dir="$HOME/.local/share/omarchy-elgato/certs"
launcher="$HOME/.local/bin/omarchy-elgato-mk2-bridge"
unit_name="omarchy-elgato-mk2-bridge.service"
unit_dst="$HOME/.config/systemd/user/$unit_name"
unit_src="$component_dir/../../systemd/user/$unit_name"

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR Elgato MK.2: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# Discover the .local hostnames of non-TLS (plain-HTTP) Elgato lights, so the
# widget pins them by a name that survives DHCP instead of by IP.
discover_http_lights() {
  have avahi-browse || return 0
  avahi-browse -rtp _elg._tcp 2>/dev/null | awk -F';' '
    $1=="=" && $3=="IPv4" && $10 !~ /tls=/ { print $7 }
  ' | sort -u | paste -sd, -
}

bridge_url() { printf 'http://%s/elgato/lights' "$LISTEN"; }

# ------------------------------------------------------------------- check

check() {
  local rc=0
  if [[ -s $certs_dir/client-chain.pem && -s $certs_dir/client.key ]] &&
     openssl x509 -in "$certs_dir/client-chain.pem" -checkend 0 >/dev/null 2>&1; then
    echo "OK   client certificate in $certs_dir"
  else
    echo "FAIL client certificate missing or expired in $certs_dir"; rc=1
  fi
  cmp -s "$component_dir/omarchy-elgato-mk2-bridge" "$launcher" &&
    echo "OK   bridge installed at $launcher" || { echo "FAIL bridge missing or outdated at $launcher"; rc=1; }
  systemctl --user is-enabled --quiet "$unit_name" &&
    echo "OK   $unit_name enabled" || { echo "FAIL $unit_name not enabled"; rc=1; }
  systemctl --user is-active --quiet "$unit_name" &&
    echo "OK   $unit_name active" || { echo "FAIL $unit_name not active"; rc=1; }
  if curl -fsS -m 8 "$(bridge_url)" >/dev/null 2>&1; then
    echo "OK   bridge reaches the MK.2 ($(bridge_url))"
  else
    echo "FAIL bridge does not reach the MK.2 (light off, or not on this network?)"; rc=1
  fi
  if [[ -d $HOME/.config/omarchy/plugins/$plugin_id ]]; then
    echo "OK   $plugin_id widget installed"
  else
    echo "FAIL $plugin_id widget not installed"; rc=1
  fi
  return "$rc"
}

# ------------------------------------------------------------------- dry-run

dry_run() {
  say "Would mint an Elgato-signed client cert into $certs_dir"
  say "  source: ${APP_ZIP:-pinned macOS Control Center download}"
  say "Would install the bridge to $launcher and enable $unit_name"
  say "  listen: $LISTEN; MK.2: ${MK2_HOST:-auto-discover via mDNS}"
  say "Would install+enable the $plugin_id bar widget"
  local http; http=$(discover_http_lights)
  say "Would point the widget at: ${HTTP_LIGHTS:-${http:-<none found>}}, ${LISTEN%%:*}"
}

# ------------------------------------------------------------------- install

configure_widget_hosts() {
  local http="$HTTP_LIGHTS"
  [[ -n $http ]] || http=$(discover_http_lights)
  # The nille widget keeps the port when it READS state, but drops it when it
  # WRITES (set/firmware) -- it sends the bare host, which then defaults to
  # 9123. So the widget host must omit the port and the bridge must listen on
  # 9123, or the toggle can never turn the light on. Warn loudly otherwise.
  local bridge_host="${LISTEN%%:*}" bridge_port="${LISTEN##*:}"
  if [[ "$bridge_port" != "9123" ]]; then
    say "  WARNING: bridge port is $bridge_port, not 9123 -- the widget's"
    say "           on/off toggle will fail (it writes to :9123). Set"
    say "           ELGATO_MK2_LISTEN to a 127.0.0.1:9123 address."
    bridge_host="$LISTEN"
  fi
  local hosts="$bridge_host"
  [[ -n $http ]] && hosts="$http, $bridge_host"
  CONFIG="$HOME/.config/omarchy/shell.json" PID="$plugin_id" HOSTS="$hosts" \
  python3 - <<'PY'
import json, os
cfg = os.environ["CONFIG"]; pid = os.environ["PID"]; hosts = os.environ["HOSTS"]
try:
    d = json.load(open(cfg))
except (OSError, ValueError):
    print("  shell.json unreadable; set the widget's 'Light addresses' to:", hosts); raise SystemExit
# A bar widget reads its settings from its INLINE entry in bar.layout.<section>,
# not from the top-level plugins[] array (see Ui/BarWidget.qml setting()).
entry = None
for section in (d.get("bar", {}).get("layout", {}) or {}).values():
    if isinstance(section, list):
        for e in section:
            if isinstance(e, dict) and e.get("id") == pid:
                entry = e
if entry is None:
    print(f"  widget not on the bar yet; enable it, then set 'Light addresses' to: {hosts}")
    raise SystemExit
# Drop any stale top-level plugins[] entry a previous version wrote.
d["plugins"] = [x for x in d.get("plugins", []) if x.get("id") != pid]
cur = (entry.get("hosts") or "").strip()
if cur and "127.0.0.1" not in cur and "localhost" not in cur:
    print(f"  widget already has custom hosts ({cur!r}); leaving as-is.")
    print(f"  to include the MK.2 bridge, add: {hosts}")
else:
    entry["hosts"] = hosts
    tmp = cfg + ".tmp"
    json.dump(d, open(tmp, "w"), indent=2)
    os.replace(tmp, cfg)
    print(f"  widget 'Light addresses' set to: {hosts}")
PY
}

install_all() {
  have python3 || die "python3 is required"
  have openssl || die "openssl is required (openssl package)"
  have curl || die "curl is required"
  have avahi-browse || say "note: avahi-browse not found; mDNS discovery and auto host detection are skipped"

  # 1. Client certificate (reuses Elgato's light PKI; ships nothing in the repo).
  say "Minting the MK.2 client certificate..."
  "$component_dir/mint-cert" --out "$certs_dir" ${APP_ZIP:+--app-zip "$APP_ZIP"} ||
    die "could not mint the client certificate"

  # 2. Bridge launcher + user service with machine-specific environment.
  install -Dm755 "$component_dir/omarchy-elgato-mk2-bridge" "$launcher" ||
    die "failed to install $launcher"
  install -Dm644 "$unit_src" "$unit_dst" || die "failed to install $unit_dst"
  local dropin_dir="$HOME/.config/systemd/user/$unit_name.d"
  mkdir -p "$dropin_dir"
  {
    echo "[Service]"
    echo "Environment=OMARCHY_ELGATO_MK2_LISTEN=$LISTEN"
    [[ -n $MK2_HOST ]] && echo "Environment=OMARCHY_ELGATO_MK2_HOST=$MK2_HOST"
    echo "Environment=OMARCHY_ELGATO_MK2_CERTS=$certs_dir"
  } > "$dropin_dir/override.conf"
  systemctl --user daemon-reload || die "failed to reload the user service manager"
  systemctl --user enable "$unit_name" || die "failed to enable $unit_name"
  systemctl --user restart "$unit_name" || die "failed to start $unit_name"
  say "Installed and started $unit_name (listen $LISTEN)"

  # 3. The bar widget (plain-HTTP lights + the bridge).
  if [[ ! -d $HOME/.config/omarchy/plugins/$plugin_id ]]; then
    say "Installing the $plugin_id bar widget..."
    omarchy-plugin-add "$plugin_repo" --yes >/dev/null 2>&1 ||
      say "note: could not auto-install the widget; run: omarchy plugin add $plugin_repo --enable"
  fi
  omarchy-plugin-enable "$plugin_id" --section right >/dev/null 2>&1 || true

  # 4. Point the widget at both lights and restart the shell. A running widget
  #    binds its inline settings at creation, so reloadConfig alone does not pick
  #    up a changed host list; restarting the shell reloads it cleanly.
  say "Pointing the widget at the lights..."
  configure_widget_hosts
  if have omarchy-restart-shell; then
    omarchy-restart-shell >/dev/null 2>&1 || true
  elif have omarchy-shell; then
    omarchy-shell shell reloadConfig >/dev/null 2>&1 || true
  fi

  # 5. Smoke test.
  if curl -fsS -m 8 "$(bridge_url)" >/dev/null 2>&1; then
    say "MK.2 reachable through the bridge."
  else
    say "note: the MK.2 did not answer yet (power it on / same network), the bridge will retry."
  fi
}

case "${1:-install}" in
  install) install_all ;;
  check) check ;;
  dry-run|--dry-run) dry_run ;;
  *) die "usage: elgato-mk2.sh [install|check|dry-run]" ;;
esac
