-- TB323FU (Lenovo Legion Y700 Gen 5 / baldur) tablet defaults for Omarchy 4.6.2.
-- Loaded from ~/.config/hypr/hyprland.lua after Omarchy defaults via:
--   dofile("/usr/share/tb323fu-omarchy/hypr-tablet.lua")

local function read_display_defaults(path)
  local cfg = {
    monitor = "DSI-1",
    scale = 2,
    refresh = 120,
    transform = 1,
  }
  local fh = io.open(path, "r")
  if not fh then
    return cfg
  end
  for line in fh:lines() do
    local k, v = line:match("^%s*([A-Z_]+)%s*=%s*([^#]+)")
    if k and v then
      v = v:gsub("^%s+", ""):gsub("%s+$", ""):gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
      if k == "MONITOR_NAME" and v ~= "" then
        cfg.monitor = v
      elseif k == "DEFAULT_SCALE" then
        cfg.scale = tonumber(v) or cfg.scale
      elseif k == "DEFAULT_REFRESH_HZ" then
        cfg.refresh = tonumber(v) or cfg.refresh
      elseif k == "DEFAULT_TRANSFORM" then
        cfg.transform = tonumber(v) or cfg.transform
      end
    end
  end
  fh:close()
  return cfg
end

local display = read_display_defaults("/etc/tb323fu/tablet-display.conf")

-- 1904x3040 portrait-native dual-DSI panel; integer 2x scaling gives 1520x952 logical landscape.
-- External USB-C DisplayPort / HDMI monitors keep Omarchy's automatic configuration.
hl.monitor({
  output = display.monitor,
  mode = string.format("preferred@%d", display.refresh),
  position = "auto",
  scale = display.scale,
  transform = display.transform,
})

-- Bind touchscreen and stylus coordinates to the internal panel so rotation stays aligned.
-- Use slightly larger gaps/border targets for finger ergonomics on an 8.8-inch display.
hl.config({
  input = {
    touchdevice = {
      output = display.monitor,
      transform = display.transform,
    },
    tablet = {
      output = display.monitor,
      transform = display.transform,
    },
  },
  general = {
    resize_on_border = true,
    extend_border_grab_area = 24,
  },
})

-- Keep kylin-virtual-keyboard floating, pinned, borderless, and non-focus-stealing.
o.window("^kylin-virtual-keyboard$", {
  float = true,
  pin = true,
  no_initial_focus = true,
  no_focus = true,
  border_size = 0,
  no_shadow = true,
})

-- Power button toggles screen off / s2idle sleep instead of opening the system menu.
o.rebind("XF86PowerOff", "Toggle screen / sleep", "/usr/bin/tb323fu-power-button", { locked = true })

-- Tablet hotkeys (for external keyboards or mapped buttons).
o.bind("SUPER + SHIFT + K", "Toggle on-screen keyboard", "/usr/bin/tb323fu-osk-toggle")
o.bind("SUPER + SHIFT + R", "Toggle auto-rotation lock", "/usr/bin/tb323fu-autorotate-toggle")
o.bind("SUPER + SHIFT + F", "Cycle tablet refresh rate", "/usr/bin/tb323fu-refresh-cycle")

-- Start tablet background daemons when Hyprland comes up.
hl.on("hyprland.start", function()
  hl.exec_cmd("/usr/bin/tb323fu-hypr-autorotate")
  hl.exec_cmd("/usr/bin/tb323fu-osk-watcher")
  hl.exec_cmd("/usr/bin/tb323fu-touch-gestures")
  hl.exec_cmd("/usr/bin/hypridle -c /etc/tb323fu/hypridle.conf")
end)
