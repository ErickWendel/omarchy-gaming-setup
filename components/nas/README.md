# Games disk sharing (NAS)

The laptop (MSI Vector A16, RTX 5080) plays the desktop's games straight off
`/wdblack_4TB` over the home network, so nothing has to be installed twice.
`config/machine.json` gives each machine its role:

| Role | Machine | What `nas.sh install` sets up |
| --- | --- | --- |
| `server` | desktop (`erickwendel-pcgamer`) | NFSv4-only server; each share (`SteamLibrary`, `Games`, `Emulation`) is its own export (they are separate btrfs subvolumes); `omarchy-nas-allow.timer` points the exports at the laptop's current IPv4, looked up over mDNS; `omarchy-nas-sleep-guard` blocks suspend/hibernate while the laptop holds a live NFS lease; ufw opens TCP 2049 (NFS) and 19999 (Netdata) to `nas.lan`; Netdata accepts the laptop's stream |
| `client` | laptop (`erickwendel-msi-vectora16`) | Automounts each share at the same path (`/wdblack_4TB/...`), so the desktop's Steam shortcuts, launchers and configs work unchanged; `hard` mounts (a Wi-Fi drop pauses the game instead of corrupting files), IPv4 only; FS-Cache (`cachefilesd`, AUR) on a fixed `nas.cache_gb` ext4 image keeps what was read on the laptop's SSD; Netdata streams to the desktop |

Both get the **Games share** bar widget (`erickwendel.games-share`): click for
details (who is connected, speed, sleep block, cache use, Wi-Fi link),
right-click for the Netdata dashboard (`http://erickwendel-pcgamer.local:19999`
from the laptop). It polls `omarchy-nas-status`.

## Wi-Fi latency and the local Steam runtimes

Wi-Fi to Wi-Fi gives about 38 MB/s for big files and about 8 ms per round
trip. Reads are fine; what hurts is thousands of small metadata operations. Steam's
Linux runtime (pressure-vessel) builds its container in `SteamLinuxRuntime_*/var`
with about 9,300 hard links on first use: about 8 minutes over the share, which looked
like a hung launch. The laptop therefore keeps its own copy of each runtime in
`~/.local/share/omarchy-nas/steam-tools/` (`nas.local_tools`), bind-mounted
over the shared path whenever SteamLibrary is mounted. Paths stay the same and
the desktop is unaffected. Side effect: the bind mount keeps SteamLibrary
mounted while the laptop is on, so the desktop stays awake until the laptop
suspends or unmounts.

### Local Proton prefixes, synced in the background

Steam's pre-launch install-script step boots Proton inside the game's prefix,
and with the prefix on the share it took 2 min 44 s for MK1. Now each shared
game's prefix (`steamapps/compatdata/<appid>`) runs from
`~/.local/share/omarchy-nas/compatdata/` on the laptop, bind-mounted over the
shared path by `omarchy-nas-prefixes.service` (four copies at a time, the
first time only); that step now takes 5 s. `omarchy-nas-prefixes-sync.timer`
uploads changed files every minute, also while a game runs, and pulls
prefixes the desktop changed while no game of theirs runs on the laptop
(Wine rewrites `pfx/user.reg` on every run, so one stat per game tells).
Copies are `rsync --update` without `--delete`. The shader cache gets a local
directory seeded once from the share and never syncs back (it is per GPU).
Turn it off with `nas.local_prefixes: false`.

To skip a first-run shader compile, seed the local copies from a laptop
install of the same game: its `steamapps/shadercache/<appid>` and the game's
own cache folder inside the prefix (for MK1,
`AppData/Local/MK12`).

The bar widget shows which game is running, what it has read from the
desktop and how long loading took; each finished load is appended to
`~/.local/state/omarchy-nas/loads.log`.

### Metadata round trips: attribute cache and free-space cache

Once the prefix was local, MK1 still hung for minutes before its window. The
share was answering metadata questions, not sending data:

- About 160 attribute checks (GETATTR) a second. The mounts now use
  `nocto,acregmin=60,acregmax=600,acdirmin=60,acdirmax=600`, so attributes
  stay cached for a minute or more, which cut them to 2 per 10 s. Game files
  rarely change and only one machine plays at a time, so that is safe here.
- About 240 free-space queries (STATFS) a second. Wine asks for free space on
  almost every file operation, and NFS has no client cache for it.
  `statfs-cache.c` (built by `nas.sh install` into
  `~/.local/lib/omarchy-nas/libstatfs-cache.so`) is preloaded into games
  played from the share and keeps each filesystem's answer for 2 s
  (`OMARCHY_NAS_STATFS_TTL_MS`). 300 queries took 861 ms over the network and
  2 ms with the cache. `steam-sync` adds it to the laptop's launch options for
  every game in the shared library and for non-Steam shortcuts that run from
  the share.

Measured on 2026-12-21, laptop on a cable and the desktop still on Wi-Fi:

| MK1 | before | after |
|---|---|---|
| Steam's pre-launch install-script step | 2 min 44 s | 5 s |
| Game window after launch | none after 4 min | 35 s |
| Free-space queries in about 3 min | 23,631 | 76 |

### Wi-Fi: the link is the limit, so cache ahead

With both machines on Wi-Fi behind the same router, a plain TCP transfer
between them gets 34–48 MB/s (every byte crosses the air twice), and NFS
reads at about 37 MB/s, so the share runs at the link's limit. A larger
read-ahead did not help; `nconnect=4` (four TCP connections per mount) keeps
one lost packet from stalling every read. What makes loads fast over Wi-Fi is
not reading the network at all: the 200 GB FS-Cache keeps whatever a game
read, and `omarchy-nas-warm` fills it ahead of time.

Cyberpunk 2077 over Wi-Fi only (2026-12-21):

| Launch | Read from the desktop | Window / title screen |
|---|---|---|
| Cold | 1.4 GB at 11–16 MB/s (small reads, one round trip each) | window at 137 s, save loaded at about 3.4 min |
| Warm (FS-Cache) | 6 MB | title screen at about 41 s |

The first 27 s of either launch is Steam checking shader downloads with
Valve (`CheckShaderDepotManifest`), not the share.

```bash
omarchy-nas-warm "Cyberpunk"        # by name, app id or folder
omarchy-nas-warm 1971870 --max-gb 40
```

It reads the smallest files first, at idle priority, until the cache would
drop below 10% free. Warming 1.9 GB took 67 s over Wi-Fi, and reading it again
took 2 s. MK1 (163 GB) does not fit whole beside other games; pass
`--max-gb`.

The slow-storage warning that blocked MK1's online play is gone. The
benchmark holds MK1's 60 FPS cap on Ultra with the 5080 at about 47% load and
100 W of 175 W, so the fans stay quiet.

## Decisions (2026-12-20)

- One machine plays at a time; both may install and update games. Nothing
  enforces it: close Steam on the other machine first.
- Proton prefixes (`compatdata`) are shared, so saves and settings follow you.
  DXVK/VKD3D shader caches are keyed per GPU, so the 5070 and 5080 keep their own.
- Laptop only, home LAN only. There is no DHCP reservation, so ufw allows the
  whole `/24` and the NFS exports allow only the laptop's mDNS address.
- Netdata is local only: not claimed, no Cloud link, no anonymous statistics
  (`check` reads `/api/v1/aclk`). Netdata 2.x still reports Cloud as
  "available" even with `cloud.d/cloud.conf` disabled.
- Wake-on-LAN is not used (the desktop is on Wi-Fi and cannot wake from
  hibernate over it). Wake the desktop by hand.

## Use

```bash
components/nas/nas.sh install      # or ./setup.sh; needs sudo
components/nas/nas.sh check
components/nas/nas.sh stream-key   # desktop: key for the laptop's machine.json
```

Laptop: copy `config/machine.laptop.example.json` to `config/machine.json`,
set `nas.netdata_stream_key`, then run `./setup.sh`. Its `skip` list leaves out
desktop-only hardware (G29, handbrake, OpenRGB, Delta, keyboard wake).

Steam on the laptop (same account) gets the desktop's setup from the desktop:

```bash
components/nas/steam-sync erickwendel@erickwendel-msi-vectora16.local
```

It exits the laptop's Steam, then adds `/wdblack_4TB/SteamLibrary` as a
library folder and copies the non-Steam shortcuts and artwork,
`compatibilitytools.d`, the per-game Proton choices and the launch options.
`DXVK/VKD3D_FILTER_DEVICE_NAME="RTX 5070"` becomes `"NVIDIA"` (`gpu.vendor`),
so the laptop never picks its Radeon 610M iGPU. Each replaced file is kept
as `*.before-steam-sync-<time>`. Run `./setup.sh` on the laptop afterwards
so the wrappers those shortcuts call (`~/.local/bin/*`) exist there.

Games the laptop already had on its own SSD (Cyberpunk 2077, Mortal Kombat 1)
are also in the shared library; Steam uses one copy and the other is left
alone.
