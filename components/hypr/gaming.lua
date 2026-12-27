-- Managed by omarchy-gaming-setup (components/hypr); local edits are replaced
-- on the next install.

-- The ultrawide, by description: its connector name changed from DP-1 to DP-2
-- when it moved to another port, and rules naming DP-1 stopped working.
local ultrawide = "desc:LG Electronics LG ULTRAWIDE"

-- Forza Horizon 5 (Proton) maps an empty, untitled window that takes
-- fullscreen while the intro videos play, covering the game with black.
-- Keep it out of the way, and open the titled game window fullscreen so the
-- intros are not shown in its small splash-sized window. omarchy-match-resolution
-- saves the ultrawide's resolution for it, so pin it there too.
o.window({ class = "steam_app_1551360", title = "^$" }, {
  float = true,
  size = { 1, 1 },
  no_focus = true,
  suppress_event = "fullscreen",
})
o.window({ class = "steam_app_1551360", title = ".+" }, { monitor = ultrawide, fullscreen = true })

-- NFS Underground 2 (non-Steam shortcut SPEED2.exe) with Pinnacle of View:
-- the DLSS add-on's 64-bit host opens its own screen-sized window, meant to
-- sit hidden behind the game. Here it took fullscreen and focus and left the
-- game tiled. Park it, still rendering, on a hidden workspace. Titles must
-- match in full, so the prefix needs a trailing ".*".
o.window({ class = "steam_app_2674037821", title = "DLSS 5 Feed host.*" }, {
  workspace = "special:nfsu2-dlss-host silent",
  no_focus = true,
})
o.window({ class = "steam_app_2674037821", title = "^NFS Underground 2$" }, { fullscreen = true })

-- NFS Most Wanted (non-Steam shortcut 3000485560) with Pinnacle of View has
-- the same DLSS host window.
o.window({ class = "steam_app_3000485560", title = "DLSS 5 Feed host.*" }, {
  workspace = "special:nfsmw-dlss-host silent",
  no_focus = true,
})

-- F1 2020 (non-Steam shortcut; its Steam emulator reports appid 1080110)
-- opened tiled and resized its swap chain to the tile (1701x1386) right
-- after starting at 3440x1440, so the resolution never stuck between launches.
-- Fullscreen alone put it on the focused monitor (the 1920x1080 HDMI one when
-- Steam had focus); pin it to the ultrawide, the game's output monitor 1.
o.window({ class = "steam_app_1080110", title = "F1 2020.*" }, { monitor = ultrawide, fullscreen = true })

-- Assetto Corsa Competizione opened on whichever monitor had focus, then
-- jumped to the ultrawide during the intro and froze there. The original
-- Assetto Corsa has its own rules (components/assetto-corsa).
o.window({ class = "^steam_app_805550$", title = "^AC2.*" }, { monitor = ultrawide, fullscreen = true })

-- Americas Launcher (native Linux AppImage) opens tiled into whatever space is
-- left. Float it at a usable size, centered on the ultrawide.
o.window({ class = "^AmericasLauncher$", title = "^Americas Launcher$" }, {
  monitor = ultrawide,
  float = true,
  center = true,
  size = { 1280, 720 },
})

-- Keep the screensaver and lock away while a game window is open. The stock
-- rule only inhibits idle for fullscreen windows, and games drop out of
-- fullscreen during launches, intros and DLSS host restarts (NFSU2 hit the
-- screensaver mid-session). A wheel or pad is not keyboard/mouse input, and
-- "focus" would let it lapse whenever another monitor's window has focus.
o.window({ class = "steam_app_.*" }, { idle_inhibit = "always" })
