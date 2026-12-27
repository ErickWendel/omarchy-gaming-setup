-- Managed by omarchy-gaming-setup (components/prompter); local edits are
-- replaced on the next install.

-- Start with the Elgato Prompter's screen off. The Prompter bar widget (or
-- omarchy-prompter-screen on) turns it on until the next login or reload.
hl.monitor({ output = "desc:IDI Elgato Prom.", disabled = true })

-- The monitor panel's saved position is applied by connector name while the
-- config loads and turns a connected Prompter back on, so repeat it by name.
-- hyprland.lua must require this file after hypr.displays.
for _, monitor in ipairs(hl.get_monitors()) do
  if (monitor.description or ""):find("Elgato Prom", 1, true) then
    hl.monitor({ output = monitor.name, disabled = true })
  end
end
