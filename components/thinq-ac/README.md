# LG air conditioner in the bar

There was no Omarchy widget for LG ThinQ air conditioners. The Omarchy
integrations that can control an AC
([kubos5/omarchy-home-assistant](https://github.com/kubos5/omarchy-home-assistant)
and others) all need a Home Assistant server. This component talks to LG
directly instead:

- `omarchy-thinq` is a client for LG's official ThinQ Connect API.
  It uses only the Python standard library. The requests are the same as in
  LG's own SDK, [`thinqconnect`](https://pypi.org/project/thinqconnect/)
  1.0.15 (Apache-2.0): the same endpoints and headers, the same public API key,
  and the same choice of target temperature for each mode.
- The `erickwendel.thinq-ac` bar widget shows the mode icon and target
  temperature while the AC is on, and a dimmed AC icon while it is off.
  Right-click turns it on or off. Left-click opens a card with power, room
  temperature, the target temperature (− / +), mode and fan speed. It only
  offers the modes and fan speeds that this AC's profile lists.

The AC is reached through LG's cloud (`api-<region>.lgthinq.com`), not over
the local Wi-Fi. Without internet access the widget shows an error.

## Install and link the LG account

```bash
components/thinq-ac/thinq-ac.sh install   # helper + widget on the bar, no sudo
omarchy-thinq setup                       # interactive
```

`setup` asks for a **personal access token (PAT)**:

1. Open <https://connect-pat.lgthinq.com> and sign in with the LG account that
   the ThinQ app uses.
2. Click **ADD NEW TOKEN**, give it a name and tick every permission
   (device list, device status, device control, …).
3. Paste the token at the hidden prompt, then confirm the country code (BR).

`setup` lists the air conditioners on the account and saves the chosen one in
`~/.config/omarchy-thinq/config.json` (mode 600). The widget's **Set up**
button runs the same command in a floating terminal.

## Commands

```bash
omarchy-thinq status          # one JSON line, what the widget reads
omarchy-thinq power toggle    # on | off | toggle
omarchy-thinq temp 23
omarchy-thinq mode COOL       # values from the AC's profile
omarchy-thinq fan AUTO
omarchy-thinq devices
omarchy-thinq refresh-profile # re-read modes/fan speeds (cached for a day)
```

## Requests to LG

- One status request every two minutes while the shell runs, one when the card
  opens, and one a few seconds after each change. The device profile is
  cached in `~/.cache/omarchy-thinq/` for a day.
- A change reads the state first (to pick the right target temperature for
  the mode) and then posts one control request. Several presses of + or −
  within 0.7 s are sent as one request.
- Values sent are checked against the AC's profile; LG's answers are
  size-capped (1 MiB), the AC's name is stripped of markup characters, and
  nothing from the response goes into a shell command.

```bash
components/thinq-ac/thinq-ac.sh check
```
