# Elgato Key Lights (incl. Key Light Air MK.2)

Control Elgato Wi-Fi lights from the Omarchy bar. Elgato's own Control Center
is Windows/macOS only; this component replaces it with a native bar widget plus
a small bridge for the newest hardware.

Two generations, two transports:

- **Older Key Lights** (e.g. Key Light Air, first generation) expose a plain
  **HTTP REST API** on `:9123`. The third-party bar widget
  [`nille.elgato-keylight`](https://github.com/nille/omarchy-elgato-keylight)
  drives these directly — power, brightness, colour temperature, per light or as
  a group.
- **Key Light Air MK.2** (`20LAM9901`, mDNS TXT `tls=CERT_1_VER_EN`) **dropped
  the HTTP API**. Its firmware now speaks **JSON-RPC 2.0 over a mutual-TLS
  WebSocket** (`wss://<ip>:9123/`), which no Linux light tool understands. This
  component adds a localhost bridge so the same widget can control it.

```
bar widget ──http──▶ 127.0.0.1:9123 (bridge) ──mTLS / wss──▶ MK.2 :9123
           └──http──────────────────────────▶ older light :9123
```

## What's in here

| File | Role |
| --- | --- |
| `elgato-mk2.sh` | Component entry: `install`, `check`, `dry-run`. |
| `mint-cert` | Mints the MK.2 client certificate from Elgato's light PKI. |
| `omarchy-elgato-mk2-bridge` | The bridge daemon (stdlib Python, no deps). |
| `../../systemd/user/omarchy-elgato-mk2-bridge.service` | User service for the bridge. |

## Why the MK.2 needs a certificate

The MK.2 completes a TLS handshake only when the client presents a certificate
that **chains to `Elgato Lights Root CA`**; a self-signed cert is rejected with
TLS alert 48 (`unknown_ca`). Elgato's desktop app signs the client certs it
presents using an **intermediate CA whose private key ships inside the macOS
Control Center bundle** (`pki_Key_Light_Air_Mk2/intermediate.key.pem`).

`mint-cert` reuses that same PKI to sign **one** `clientAuth` leaf for local
control of your own lights, then discards the CA key. It:

1. Downloads a pinned macOS Control Center build (hash-checked), or uses a
   `--app-zip` you already have.
2. Extracts `pki_Key_Light_Air_Mk2`, signs a fresh EC P-256 leaf with the
   intermediate CA.
3. Installs `client-chain.pem` (leaf + intermediate), `client.key`, and the
   public `root.crt.pem` into `~/.local/share/omarchy-elgato/certs` (mode 600).
4. Wipes the temp dir — the intermediate **private key is never stored**.

No pairing is required: an Elgato-intermediate-signed `clientAuth` leaf is
accepted by any MK.2 on the network. **Nothing certificate-related is ever
committed to this repository** (see `.gitignore`).

## Install

As part of the full setup:

```bash
./setup.sh
```

Or on its own:

```bash
components/elgato-mk2/elgato-mk2.sh install
```

This mints the cert, installs and enables the `omarchy-elgato-mk2-bridge` user
service, installs/enables the bar widget, and points the widget at both the
MK.2 (via the bridge) and any plain-HTTP lights (pinned by their `.local`
names so they survive DHCP). Re-running is safe; an existing valid cert is kept
unless you pass `--force` to `mint-cert`.

Check it:

```bash
components/elgato-mk2/elgato-mk2.sh check
```

## Configuration

Set these in `config/machine.env` (see `config/machine.example.env`):

- `ELGATO_MK2_LISTEN` — loopback `host:port` the bridge serves (default
  `127.0.0.1:9123`). The widget's "Light addresses" points here.
- `ELGATO_MK2_HOST` — a fixed MK.2 address to skip mDNS discovery.
- `ELGATO_MACOS_APP_ZIP` — a local macOS app zip to mint from instead of
  downloading.
- `ELGATO_HTTP_LIGHTS` — addresses/hostnames of non-MK.2 lights for the widget
  (default: auto-discover `.local` names).

The widget's manual-host list **disables its mDNS auto-discovery**, which is why
the installer pins the plain-HTTP lights explicitly alongside the bridge.

## Bridge endpoints

The daemon serves the legacy Elgato REST shapes on loopback and translates each
to a JSON-RPC call:

| HTTP | JSON-RPC method |
| --- | --- |
| `GET /elgato/lights` | `get.elgato.lights` |
| `PUT /elgato/lights` | `put.elgato.lights` |
| `GET /elgato/accessory-info` | `get.elgato.accessory-info` |
| `PUT /elgato/accessory-info` | `put.elgato.accessory-info` |
| `POST /elgato/identify` | `post.elgato.identify` |

It opens a fresh mTLS WebSocket per request (with one reconnect retry) and
auto-discovers the MK.2 over mDNS (the `_elg._tcp` service advertising `tls=`),
caching the address for 60 s.

## Troubleshooting

- **`check` says the bridge can't reach the MK.2**: make sure the light is
  powered and on the same network. `journalctl --user -u
  omarchy-elgato-mk2-bridge` shows the daemon's log.
- **Widget shows the MK.2 as reachable but its toggle won't turn it on**: the
  bridge must listen on port **9123**. When the nille widget *writes*
  (on/off, brightness, temperature) it drops the port from the host and falls
  back to the default 9123, even though it keeps the port when it *reads*
  state. A bridge on any other port reads fine but silently fails every write.
  Keep `ELGATO_MK2_LISTEN` on `127.0.0.1:9123` and the widget host portless
  (just `127.0.0.1`).
- **Cert expired / light replaced**: `components/elgato-mk2/mint-cert --force`.
- **Widget shows the light by IP, not a name**: the MK.2 ships an empty display
  name; the bridge substitutes its product name. Rename it from the widget to
  store a name on the light itself.
- **Multiple MK.2 lights**: this bridge instance serves the first one
  discovered. Run a second instance on another port for a second unit.

## Notes

- Confirmed against Key Light Air MK.2 firmware 1.1.11 (build 153) and Control
  Center 1.9.2 (Windows `1.9.2.905`, macOS `1.9.2.21032`).
- The bridge and widget use only the Python 3 standard library and tools already
  present on Omarchy (`openssl`, `curl`, `avahi`).
