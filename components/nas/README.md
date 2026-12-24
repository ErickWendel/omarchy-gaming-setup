# Games disk sharing (NAS)

The laptop (MSI Vector A16, RTX 5080) plays the desktop's games straight off
`/wdblack_4TB` over the home network, so nothing has to be installed twice.
`config/machine.json` gives each machine its role:

| Role | Machine | What `nas.sh install` sets up |
| --- | --- | --- |
| `server` | desktop (`erickwendel-pcgamer`) | NFS server (v3 for the games, v4.1 for the laptop's lease), mountd on a fixed port (20048); each share (`SteamLibrary`, `Games`, `Emulation`) is its own export (they are separate btrfs subvolumes); `omarchy-nas-allow.timer` points the exports at the laptop's current IPv4, looked up over mDNS; `omarchy-nas-sleep-guard` blocks suspend/hibernate while the laptop holds a live NFS lease; ufw opens TCP 2049 (NFS), 20048 (mountd) and 19999 (Netdata) to `nas.lan`; Netdata accepts the laptop's stream |
| `client` | laptop (`erickwendel-msi-vectora16`) | Automounts each share at the same path (`/wdblack_4TB/...`), so the desktop's Steam shortcuts, launchers and configs work unchanged; NFSv3 with attributes cached for an hour (see [below](#nfsv3-and-the-metadata-prewarm)); `hard` mounts (a Wi-Fi drop pauses the game instead of corrupting files), IPv4 only; a small read-only v4.1 mount at `/run/omarchy-nas/lease` holds the lease the desktop's sleep guard looks for; `omarchy-nas-prewarm.service` prewarms each game's file metadata as it starts; FS-Cache (`cachefilesd`, AUR) on a fixed `nas.cache_gb` ext4 image keeps what was read on the laptop's SSD; Netdata streams to the desktop |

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
uploads changed files every minute, but not while a game runs (the uploads
would share the Wi-Fi link with the game's reads; the first pass after it
exits catches up), and pulls prefixes the desktop changed while no game of
theirs runs on the laptop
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

- About 160 attribute checks (GETATTR) a second. The mounts use `nocto`
  and cache attributes (an hour since NFSv3, see below), which cut them to
  2 per 10 s. Game files rarely change and only one machine plays at a time,
  so that is safe here.
- About 240 free-space queries (STATFS) a second. Wine asks for free space on
  almost every file operation, and NFS has no client cache for it.
  `statfs-cache.c` (built by `nas.sh install` into
  `~/.local/lib/omarchy-nas/libstatfs-cache.so`) is preloaded into games
  played from the share and keeps each filesystem's answer for 2 s
  (`OMARCHY_NAS_STATFS_TTL_MS`). 300 queries took 861 ms over the network and
  2 ms with the cache. `omarchy-nas-steam` adds it to the laptop's launch options for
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
not reading the network at all: the 400 GB FS-Cache keeps whatever a game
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
took 2 s. Pass `--max-gb` to leave room for other games.

The cache is shared by every game. To make it bigger, raise `nas.cache_gb`
and rerun `nas.sh install`: it grows in place and keeps its contents.

MK1's slow-storage warning, which blocks online play, came back on 2026-12-22:
its benchmark reported 20 MB/s. Bandwidth is not the limit there; the round
trip of each small read is. Random 64 KB reads, one at a time:

| Laptop reads from | Speed |
|---|---|
| The share, both machines on Wi-Fi | 15 MB/s (4.4 ms each) |
| The share, laptop on a cable | 17-32 MB/s (about 2.8 ms each) |
| FS-Cache, read before | 1,700-1,900 MB/s |

Eight reads at once reach 105-116 MB/s, and a larger read-ahead changed
nothing. A cable on the desktop as well should cut the round trip further (not
measured). Plug the laptop's cable in before the share mounts: NFS keeps its
Wi-Fi connections until it reconnects.

The benchmark holds MK1's 60 FPS cap on Ultra with the 5080 at about 47% load and
100 W of 175 W, so the fans stay quiet.

## NFSv3 and the metadata prewarm

Measured on 2026-12-22, both machines on Wi-Fi (50-55 MB/s at best before
the 160 MHz fix below, about 70 MB/s after; about 4 ms a round trip), with
`omarchy-nas-bench`.

**What was slow.** Data was not the problem: FS-Cache served a 342 MB file
in 0.15 s on the second read (9.8 s the first time). The problem was round
trips per file:

- **Extended attributes.** Wine reads `user.DOSATTRIB` and
  `user.WINEREPARSE` on every file it looks up. NFS 4.2 sends each read to
  the desktop, and the kernel never caches a "no such attribute" answer:
  190,136 GETXATTR in 40 minutes, about 350 a second while Forza Horizon 5
  showed a black screen. It took about 9 minutes to reach its menu.
- **OPEN and CLOSE.** NFSv4 sends both for every file opened, uncached. On
  NFS 4.1, opening 3,000 of FH5's files took 27 s cold and 21 s even with
  every attribute already cached.

NFSv3 has neither: no extended attributes (Wine's reads fail at once on the
laptop, and Wine falls back as on any filesystem without them) and no open
state. With attributes and permissions cached, opening a file sends nothing:

| FH5, open and close 3,000 files, caches dropped as after a boot | Time | NFS requests |
|---|---|---|
| NFS 4.1 | 27 s | 9,093 |
| NFS 4.1, after the prewarm | 21 s | 6,023 (OPEN, CLOSE) |
| NFSv3 | 27 s | 7,634 (LOOKUP, ACCESS) |
| NFSv3, after the prewarm | **0.03 s** | **0** |
| NFSv3, after the prewarm, reading 64 KB of each (FS-Cache) | 1.3 s | 0 |
| Same files in the page cache | 0.13 s | 0 |

**The prewarm.** `omarchy-nas-prewarm.service`, a user service, watches for
game launches (Steam games and non-Steam shortcuts both start as
`SteamLaunch AppId=...`). For a game on the share, it lists every folder
(names and attributes come with the listing) and opens and closes every
file, 64 at a time. No file data is read. FH5's 22,139 files and 3,013
folders take 3.4 s cold (longer while the game itself loads beside it) and
0.5 s when they are still cached, with no NFS requests. Files the game reads
come from the desktop once and then from FS-Cache, so nothing is downloaded
that the game does not ask for. `omarchy-nas-prewarm <folder>` runs it by
hand.

Two kernel rules decided how it runs. Every `access()` call goes to the
server, so it opens files instead (NFSv3 sends no OPEN or CLOSE). A cached
permission answer is ignored by a process that logged in after it was
cached, and a root service starting the walk through `runuser` is a new
login every time: each walk then re-asked the desktop about all 22k files
(25,571 ACCESS requests on a fully warm launch). As a user service it
shares the login of the session Steam runs in, so the game uses its answers.

**Staleness.** Attributes are trusted for an hour (`actimeo=3600`, `nocto`).
Before prewarming a Steam game, the service reads its build id through the
lease mount, which caches for seconds. If Steam updated the game on the
desktop since the last launch, the walk first fetches every file's
attributes fresh (`statx` with `AT_STATX_FORCE_SYNC`), so the game never
sees a stale size and FS-Cache drops the changed files. The prefix sync has
its own NFSv3 view of `compatdata`, cached for 3 s, so a save made on the
desktop is seen on its next pass.

**The lease mount.** NFSv3 keeps no lease, and the desktop's sleep guard
counts NFSv4 leases. A read-only v4.1 mount at `/run/omarchy-nas/lease` comes
up with the shares and holds one.

Cyberpunk 2077 on NFSv3 (2026-12-22), time from the launch command:

| Launch | Read from the desktop | Ready ("press to continue") |
|---|---|---|
| First ever on v3, Steam closed first | 1.5 GB | about 90 s (Steam itself took the first 55 s) |
| After a boot (caches dropped), Steam open | 7 MB, 776 requests (3.3 s summed) | about 40 s |

Forza Horizon 5 on NFSv3 (2026-12-22), time from the launch command to the
title screen. About 20 s of it is the game's own intros and logos:

| Launch | NFS requests | Title screen |
|---|---|---|
| NFS 4.2, before this change | 190,136 GETXATTR alone | about 9 min |
| First ever on v3, Steam closed first | | about 80 s |
| After a boot (caches dropped) | 46,866, nearly all the prewarm's one cold pass (22 s beside the game) | about 50 s |
| Played before, still cached | 407 (6 ACCESS); the prewarm took 0.5 s | about 45 s |

More games, 2026-12-22 (with the Wi-Fi at 160 MHz). "After a boot" drops the
laptop's page cache first; FS-Cache on the SSD stays, as it does across a
reboot.

| Game | Launch | Ready | Read from the desktop |
|---|---|---|---|
| Cyberpunk 2077 | after a boot, from the share | "press to continue" at ~40 s | 0 MB, 785 requests (3.1 s summed) |
| Cyberpunk 2077 | after a boot, same build from the laptop's SSD (bound over the share path) | "press to continue" at ~40 s | none |
| Mortal Kombat 1 | first on v3 | title at 100-128 s | 1.7 GB |
| Mortal Kombat 1 | next launches | title at ~80 s | 1.2, 1.07, 0.46, 0.39 GB |
| NFS Underground 2 (shortcut) | after a boot | "Press Enter Key" at 10-15 s | 0 MB |
| God of War II (PCSX2) | after a boot | first prompt at 15-20 s | 88 MB |
| YARG, ~75k songs (510k files and folders) | first scan | menu at ~6 min | 22 GB |
| YARG | rescan, before the song prewarm | menu at ~7.9 min | 132 MB, 255k requests |
| YARG | rescan after a boot, with the song prewarm | menu at ~55 s | 184 MB |
| YARG | rescan, cached | menu at ~9 s | 0 MB, 7 requests |

Cyberpunk loads as fast from the share as from the SSD, at the 5 s
resolution of the screenshots. Mortal Kombat 1 picks different fighters and
stages at each start, so each launch streams some assets for the first time.
A trace of two launches in a row (the `nfs:nfs_initiate_read` tracepoint) had
no page read twice: FS-Cache served everything already read.

**YARG.** YARG checks its song cache one file at a time. Over Wi-Fi that is
~7 ms a file, and after the 22 GB first scan the kernel had dropped 190k of
the 510k cached entries. Two changes:

- The YARG launcher (`components/yarg/yarg-launch`) runs
  `omarchy-nas-prewarm` on the song folders as YARG starts, when it is
  installed (laptop only). It runs from the launcher rather than the
  service: the songs are outside YARG's folder, and the shortcut's command
  line names `~/.local/bin/omarchy-yarg`, not the share. In the slow rescan
  above, YARG finished 22 s after a prewarm began.
- `install` sets `vm.vfs_cache_pressure = 10`
  (`/etc/sysctl.d/90-omarchy-nas.conf`), so the kernel drops file data
  before file metadata. Dropped data comes back from FS-Cache on the SSD;
  dropped metadata costs a round trip each.

**Steam's runtimes.** A launch's command line names
`SteamLinuxRuntime_sniper` and Proton before the game. The prewarm skips
Steam's own tool folders, so it walks the game's folder.

**Wi-Fi at 160 MHz.** The laptop's MediaTek card linked at 80 MHz (1.2
Gbit/s) on the same router channel where the desktop links at 160 MHz (2.4
Gbit/s). Its radio supports 160 MHz; the country table in its firmware
(CLC) held it back. `install` writes `options mt7921_common disable_clc=1`,
which applies on the next boot. After that change, an uncached 1 GB read
from the share went from 50-55 MB/s to 69 MB/s, and iperf3 from the desktop
measures 580 Mbit/s. That is about the ceiling while both machines are on
Wi-Fi: every byte goes over the air twice, desktop to router and router to
laptop. Cold data (a game's first launch, a new area) is bound by this; a
cable on the desktop is the next step up.

`omarchy-nas-bench` measures all of this:

```bash
omarchy-nas-bench launch 1091500 120 --cold --shots /tmp/cp   # start a game, watch it, screenshot every 5 s
omarchy-nas-bench replay /wdblack_4TB/SteamLibrary/steamapps/common/ForzaHorizon5 --files 3000 --bytes 0 --cold
omarchy-nas-bench watch 240                                   # while a game loads
```

## A fixed address for the share

FS-Cache files everything under the server's **IP address**; it never sees the
hostname. When DHCP moved the desktop from .89 to .103, the 54 GB cached until
then was orphaned and every game loaded cold again. mDNS also answered with the
desktop's Wi-Fi address while both machines were on a cable.

So the share has its own pair of addresses, `nas.link` in `config/machine.json`
(10.77.0.1 desktop, 10.77.0.2 laptop), on top of whatever the router gives.
`omarchy-nas-link`, a NetworkManager dispatcher script on both, keeps the
address on the connected cable, else on Wi-Fi. The laptop mounts from
`omarchy-games` (`nas.server`), a name `install` writes to `/etc/hosts`. No
router setting is involved, so a new router or network changes nothing, as long
as both machines are on the same LAN.

Tested 2026-12-24: disconnecting the desktop's cable in the middle of a read
paused it for 0.3 s; it carried on over Wi-Fi and went back to the cable.

### Cable against Wi-Fi

Measured on 2026-12-24 without FS-Cache, both machines on the same link, two
runs each. The desktop's cable goes through a mesh or powerline unit, and its
hop to the router takes 3.7 ms (the laptop's takes 1.1 ms).

| | Wi-Fi | Cable |
|---|---|---|
| 1 MB reads in order, 8 at once | 59-65 MB/s | 111 MB/s |
| 64 KB random reads, 8 at once | 39 MB/s | 78 MB/s |
| 64 KB random reads, one at a time | 12 MB/s | 16-17 MB/s |
| Opening 1,000 files, nothing cached | 14.6 s | 8.1 s |

Seconds from the game's process starting to its title screen (screenshots every
2 s). Steam's own steps before that took 12-39 s and do not depend on the link:

| | Wi-Fi | Cable | Played before (FS-Cache) |
|---|---|---|---|
| Cyberpunk 2077 | 72, 72 | 49, 49 | 37 |
| Forza Horizon 5 | 65, 63 | 53, 52 | 48 |
| Mortal Kombat 1 | 108, 112 | 80, 94 | 64 |

## Emulator saves

Both machines play the same saves, straight from `/wdblack_4TB/Emulation`.

- **Folders.** `components/emulators/saves.py` (part of `emulators.sh install`)
  keeps RetroArch, Ryujinx, DuckStation, shadPS4 and Azahar saves in
  `Emulation/saves` and links each home folder there. EmuDeck did the reverse,
  with links that still named the Steam Deck's `/home/deck`. PCSX2, RPCS3 and
  Vita3K write to the games disk through their own settings.
- **First install.** The newest file wins and the replaced one is backed up in
  `~/.local/state/omarchy-gaming-setup/backups/emulator-saves/`. Ryujinx
  numbers its saves and keeps an index of them, so its folders are never mixed:
  the machine that installs first provides them, and the other's are backed up.
  Run it first on the machine with the progress to keep.
- **Freshness.** The games' hour-long attribute cache would show the laptop an
  old save after a session on the desktop. `Emulation/saves` and
  `Emulation/storage` are mounts of their own on the laptop: attributes last
  3 s, files are checked on open, no FS-Cache.

Close a game on one machine before starting it on the other; nothing merges
two sessions.

## Games on a trip

The laptop's **Games share** widget lists the desktop's games with their
sizes. **Download** copies one to the laptop's SSD; **Travel mode** makes Steam
play from there when the desktop is out of reach.

**What can be downloaded.** Steam games, and the shortcuts whose program is in
`/wdblack_4TB/Games` (NFSU2, NFSMW, F1 2020, Rocket League, and FIFA 23 with its
Mod Manager and mods), and GTA VI with VODKA from `/wdblack_4TB/Launchers`
([`components/gta6`](../gta6/gta6.sh)). Emulated games are listed one by one
(below); YARG is not. The search field filters by name or console. A game that
needs a Proton version the laptop lacks brings it along. Games whose own DRM
wants the internet still do.

**Emulated games.** Every Steam shortcut that starts PCSX2, RetroArch, Ryujinx
or RPCS3 with a game from `Emulation/roms`. The download has the game and, for
PS2, its texture pack. The emulator's first game also brings its BIOS, launch
scripts and all of its saves (not one game's: memory cards and Ryujinx's save
index are shared), and removing the last game takes them away again. The
emulators themselves must be installed on the laptop. At home these games keep
playing from the desktop; the copies are used in Travel mode only. Back home,
changed saves go to the desktop. Saves changed on both PCs show as an entry
such as "PlayStation 2 saves", which asks whose to keep: per file for PCSX2 and
RetroArch, per save folder for RPCS3, all together for Ryujinx. Games, BIOS,
scripts and textures are only copied from the desktop, never back. `.cue`, `.m3u`
and `.gdi` games are not listed, because they need files only they name.

In Travel mode the list has only the games on the laptop.

**Several at once.** Games clicked while another downloads show as scheduled
and follow one at a time, in the order they were clicked.

**Which copy plays.** At home the copy is bind-mounted over the shared folder,
so paths, shortcuts and mods stay the same, but only while it is the same
version as the desktop's. During an update the laptop plays from the share.

**Travel mode.** The laptop knows home by its router's MAC address, learned
whenever the desktop answers.

| Desktop out of reach | What happens |
| --- | --- |
| On another network | travel mode after 30 s |
| No network at all | travel mode after 3 min (a router restarting is not a trip) |
| Home network, desktop off | a notification; the switch in the widget turns it on |
| A game is running | nothing until it closes |

Switching restarts Steam if it is open. Away from home, Steam can hang on the
missing share, so it is killed if it has not closed in 30 s. Back home it switches
off by itself. Turned on by hand, it stays on until you have been away and back,
or turn it off.

**The sync back home** (`omarchy_nas_sync.py`) compares each file on both
sides with a record of the last sync:

| Since the last sync | What happens |
| --- | --- |
| Changed or added on one side | copied to the other |
| Different Steam versions | the newer one wins; the desktop's Steam sees it once it is closed and opened |
| Same file changed on both (mods) | the widget asks which PC's to keep |
| Saves changed on both | the widget asks, with both dates; neither side is touched until then |
| Deleted on one side | the widget asks; never repeated by itself |

It waits while the game runs on either PC, and stops while any game runs on the
laptop. Nothing is written to the desktop unless its own service answered in the
last 3 minutes. What a sync replaces is kept: on the laptop in
`~/.local/share/omarchy-nas/backups`, on the desktop in `.omarchy-nas-backups`
of the share (saves of shortcuts: `~/.local/state/omarchy-nas/offline/backups`).
Nothing deletes these backups; clear them by hand.

Steam games' saves are in their prefixes, which `omarchy-nas-prefixes` syncs.
Shortcuts keep theirs on each PC's own disk (GTA VI in `~/.local/share/vodka/data`), so for downloaded ones the desktop
mirrors the prefix's user folder into the share and takes the laptop's changes
from there. Saves move as a whole set, removed files included: games rotate
numbered saves, and half of each session would be neither. The first sync asks
which saves to keep if both PCs have some.

Before a trip, start GTA VI once at home: umu downloads its runtime and VODKA
prepares shaders for the laptop's GPU on the first run.

**A game installed while away** shows as "only on the laptop", with **Copy to PC**.

**Disk space.** The cache image is sparse: it takes what the cache holds, not
`nas.cache_gb`. Every 5 minutes `omarchy-nas-cache-space` returns freed blocks to
the SSD and keeps 50 GB free, plus what a running download needs. To shrink the
cache it grows a ballast file inside it, and `cachefilesd` drops the files read
longest ago to fit. The rest of the cache stays.

```bash
omarchy-nas-offline status                 # what the widget shows
omarchy-nas-offline download steam:367520
omarchy-nas-offline travel on
journalctl --user -u omarchy-nas-offline   # what it did, on either PC
```

A polkit rule lets this user start and stop the three units behind it
(`omarchy-nas-travel`, `omarchy-nas-offline-binds`, `omarchy-nas-cache-space`)
without a password. Install on both PCs: without the desktop's half, nothing is
sent back.

## Decisions (2026-12-20)

- One machine plays at a time; both may install and update games. Nothing
  enforces it: close Steam on the other machine first.
- Proton prefixes (`compatdata`) are shared, so saves and settings follow you.
  DXVK/VKD3D shader caches are keyed per GPU, so the 5070 and 5080 keep their own.
- Laptop only, home LAN only. There is no DHCP reservation, so ufw allows the
  whole `/24` and the NFS exports allow only the laptop's fixed address and its
  mDNS one.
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

Steam on the laptop (same account) follows the desktop's on its own. Every
5 minutes the desktop's `omarchy-nas-steam-export.timer` (a user unit)
writes its Steam setup into the share, at
`/wdblack_4TB/SteamLibrary/.omarchy-nas/steam`: the shared library's game
list, the per-game Proton choices, launch options, non-Steam shortcuts and
their artwork, `compatibilitytools.d`, and the app-launcher entries Steam
made for the shared games (`~/.local/share/applications`, with their
`steam_icon_<id>` icons). An export that finds nothing new
takes about 0.3 s and changes nothing.

On the laptop, `omarchy-nas-steam-pull.timer` checks a minute after login and
then every 5 minutes. When the desktop is reachable and the export changed,
it closes Steam, applies the setup and starts Steam again, then notifies
"New games from the desktop" with their names. While a game runs it waits
for the next check. What it applies:

- `/wdblack_4TB/SteamLibrary` as a library folder, with the desktop's game
  list, so a game installed on the desktop shows as installed on the laptop.
- The Proton builds whose files changed, and the per-game Proton choices.
- The launch options, with `DXVK/VKD3D_FILTER_DEVICE_NAME="RTX 5070"` turned
  into `"NVIDIA"` (`gpu.vendor`) so the laptop never picks its Radeon 610M,
  and the free-space cache preload on every game from the share.
- The desktop's shortcuts and artwork. Shortcuts made on the laptop stay; one
  the desktop deleted goes.
- The desktop's app-launcher entries, so the games show up in the Omarchy
  app launcher (Steam only writes them on the machine that installed the
  game). An entry the laptop made itself is never replaced, and the ones
  it added go when the desktop uninstalls the game.
- A launcher entry for every non-Steam shortcut (`steam-shortcut-<appid>.desktop`,
  on both machines), launched through Steam with the shortcut's artwork as
  its icon. `omarchy-nas-steam launchers` rewrites them at once.

The game list comes from the `appmanifest_*.acf` files on the share, not the
`apps` list in `libraryfolders.vdf`, which Steam often leaves stale.

Each file it replaces is kept as `*.before-omarchy-nas`. To push at once
instead of waiting, run on the desktop:

```bash
components/nas/steam-sync erickwendel@erickwendel-msi-vectora16.local
```

Run `./setup.sh` on the laptop too, so the wrappers those shortcuts call
(`~/.local/bin/*`) exist there.

The laptop keeps no game installs of its own, except those downloaded for a
trip (above): its old copies of Cyberpunk 2077
and Mortal Kombat 1 were deleted on 2026-12-22, and the space went to the cache.
