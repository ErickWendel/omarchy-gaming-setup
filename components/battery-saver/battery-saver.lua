-- Managed by omarchy-gaming-setup (components/battery-saver); local edits are
-- replaced on the next install.

-- On battery, run the laptop panel at the slower mode the battery-saver service
-- picked (60 Hz on the MSI's 240 Hz panel). The service writes "<output>
-- <mode>" to a state file and reloads Hyprland; loaded after Omarchy's monitor
-- settings, this rule wins over the mode saved in the monitor panel. Back on
-- external power the file is gone and the saved mode applies again.

local paths = require("default.hypr.paths")

local MODE_FILE = paths.state_home .. "/omarchy-gaming-setup/battery-saver-mode"
local POWER_SUPPLY = "/sys/class/power_supply"

local function read(path)
  local file = io.open(path, "r")
  if not file then
    return nil
  end
  local value = file:read("*l")
  file:close()
  return value
end

-- A stale file (the service stopped before the plug went in) must not slow the
-- panel on external power, so check the power source here too.
local function on_battery()
  local listing = io.popen("ls " .. POWER_SUPPLY .. " 2>/dev/null")
  if not listing then
    return false
  end
  local mains, online = false, false
  for name in listing:lines() do
    if read(POWER_SUPPLY .. "/" .. name .. "/type") == "Mains" then
      mains = true
      online = online or read(POWER_SUPPLY .. "/" .. name .. "/online") == "1"
    end
  end
  listing:close()
  return mains and not online
end

local function battery_rule()
  local line = read(MODE_FILE)
  if not line then
    return nil
  end
  local output, mode = line:match("^([%w._-]+) (%d+x%d+@[%d.]+)$")
  if not output or not on_battery() then
    return nil
  end
  return { output = output, mode = mode }
end

local function apply(only)
  local rule = battery_rule()
  if rule and (not only or only == rule.output) then
    hl.monitor(rule)
  end
end

apply()

hl.on("hyprland.start", function()
  apply()
end)

hl.on("monitor.added", function(monitor)
  apply(monitor and monitor.name)
end)
