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
  gestures = {
    workspace_swipe_cancel_ratio = 0.15,
  },
  misc = {
    mouse_move_enables_dpms = false,
    key_press_enables_dpms = false,
  },
})

-- Disable Hyprland's instant DPMS alpha snap so tb323fu-screen-power owns smooth backlight fades.
hl.animation({ leaf = "fadeDpms", enabled = false })

-- Native 120 FPS hold-last-frame rotation animation plugin (optional).
local rotanim_so = "/usr/lib/tb323fu-omarchy/tb323fu-rotanim.so"
local ra_fh = io.open(rotanim_so, "r")
if ra_fh then
  ra_fh:close()
  if hl.plugin and type(hl.plugin.load) == "function" then
    hl.plugin.load(rotanim_so)
  end
end

-- Pure wl_touch delivery for focused Wayland windows/popups (loaded BEFORE hyprgrass
-- so its PRE touch.down listener suppresses hyprgrass's refocus() pointer synthesis
-- that otherwise dismisses Chromium selection handles and Copy menu).
local touch_popup_so = "/usr/lib/tb323fu-omarchy/tb323fu-touch-popup.so"
local tp_fh = io.open(touch_popup_so, "r")
if tp_fh then
  tp_fh:close()
  if hl.plugin and type(hl.plugin.load) == "function" then
    hl.plugin.load(touch_popup_so)
  end
end

-- Native Hyprland touchscreen gestures via hyprgrass-0.57 (optional).
-- Keeps native 1-finger browser/app scrolling intact (do NOT load hypr-osk).
local hyprgrass_so = "/usr/lib/tb323fu-omarchy/hyprgrass.so"
local hg_fh = io.open(hyprgrass_so, "r")
if hg_fh then
  hg_fh:close()
  if hl.plugin and type(hl.plugin.load) == "function" then
    hl.plugin.load(hyprgrass_so)
  end
end

if hl.plugin and hl.plugin.hyprgrass then
  hl.config({
    plugin = {
      hyprgrass = {
        sensitivity = 3.5,
        long_press_delay = 400,
        resize_on_border_long_press = true,
        edge_margin = 20,
      },
    },
  })

  local hg = hl.plugin.hyprgrass
  local extras_path = "/usr/share/tb323fu-omarchy/tb323fu-hyprgrass-extras.lua"
  local extras_fh = io.open(extras_path, "r")
  local extras = nil
  if extras_fh then
    extras_fh:close()
    extras = dofile(extras_path)
  end

  -- Workspace navigation (3-finger horizontal or bottom edge horizontal).
  hg.gesture({
    pattern = { kind = "swipe", fingers = 3, direction = "horizontal" },
    action = "workspace",
  })
  hg.gesture({
    pattern = { kind = "edge", origin = "down", direction = "horizontal" },
    action = "workspace",
  })

  -- Edge launchers: 1-finger bottom-up = OSK, 2-finger bottom-up = App Grid, top-down = Quick Settings.
  hg.bind({
    pattern = { kind = "edge", origin = "down", direction = "up" },
    action = hl.dsp.exec_cmd("/usr/bin/tb323fu-osk-toggle"),
  })
  hg.bind({
    pattern = { kind = "edge", origin = "down", direction = "up", fingers = 2 },
    action = hl.dsp.exec_cmd("omarchy-shell omarchy.dock apps"),
  })
  hg.bind({
    pattern = { kind = "edge", origin = "up", direction = "down" },
    action = hl.dsp.exec_cmd("omarchy-shell -q shell toggle tb323fu.quicksettings"),
  })

  -- Horizontal inward edge swipes = smart Back (OSK -> overlay panel -> Escape).
  hg.bind({
    pattern = { kind = "edge", origin = "left", direction = "right" },
    action = hl.dsp.exec_cmd("/usr/bin/tb323fu-back-action"),
  })
  hg.bind({
    pattern = { kind = "edge", origin = "right", direction = "left" },
    action = hl.dsp.exec_cmd("/usr/bin/tb323fu-back-action"),
  })

  -- Live edge sliders: left edge = brightness, right edge = volume (swipe UP to increase).
  if extras then
    hg.gesture({
      pattern = { kind = "edge", origin = "left", direction = "vertical" },
      action = extras.brightness_action({
        direction = "vertical",
        min_value = 2,
        flip = true,
        throttle_ms = 60,
      }),
    })
    hg.gesture({
      pattern = { kind = "edge", origin = "right", direction = "vertical" },
      action = extras.volume_action({
        direction = "vertical",
        max_volume = 1.0,
        flip = true,
        throttle_ms = 60,
      }),
    })
  end

  -- 3-finger window/shell controls.
  hg.bind({
    pattern = { kind = "swipe", fingers = 3, direction = "up" },
    action = hl.dsp.exec_cmd("omarchy-shell -q shell toggle tb323fu.switcher"),
  })
  hg.bind({
    pattern = { kind = "swipe", fingers = 3, direction = "down" },
    action = hl.dsp.exec_cmd("omarchy-hyprland-window-minimize"),
  })
  hg.bind({
    pattern = { kind = "tap", fingers = 3 },
    action = hl.dsp.window.float({ action = "toggle" }),
  })
  hg.bind({
    pattern = { kind = "longpress", fingers = 3 },
    action = hl.dsp.window.drag(),
    mouse = true,
  })

  -- 4-finger window management & virtual trackpad toggle.
  hg.bind({
    pattern = { kind = "tap", fingers = 4 },
    action = hl.dsp.exec_cmd("/usr/bin/tb323fu-trackpad-toggle"),
  })
  hg.bind({
    pattern = { kind = "swipe", fingers = 4, direction = "down" },
    action = hl.dsp.window.close(),
  })
  hg.bind({
    pattern = { kind = "swipe", fingers = 4, direction = "up" },
    action = hl.dsp.window.fullscreen({ mode = "fullscreen" }),
  })
  hg.bind({
    pattern = { kind = "swipe", fingers = 4, direction = "left" },
    action = hl.dsp.window.move({ workspace = "r-1" }),
  })
  hg.bind({
    pattern = { kind = "swipe", fingers = 4, direction = "right" },
    action = hl.dsp.window.move({ workspace = "r+1" }),
  })
end

-- Re-arm tb323fu-touch-popup post-delivery listeners AFTER hyprgrass registers its
-- touch handlers so pre-listener suppresses hyprgrass's refocus() pointer synthesis
-- while gestures still run before pure wl_touch delivery.
if hl.plugin and hl.plugin.tb323fu_touch_popup and type(hl.plugin.tb323fu_touch_popup.arm_post) == "function" then
  hl.plugin.tb323fu_touch_popup.arm_post()
end

-- Power button & hardware double-tap wake gesture route through tb323fu-screen-power.
o.rebind("XF86PowerOff", "Toggle screen / sleep", "/usr/bin/tb323fu-screen-power toggle", { locked = true })
o.bind("XF86WakeUp", "Wake screen", "/usr/bin/tb323fu-screen-power wake", { locked = true })

-- Tablet hotkeys (for external keyboards or mapped buttons).
o.bind("SUPER + SHIFT + K", "Toggle on-screen keyboard", "/usr/bin/tb323fu-osk-toggle")
o.bind("SUPER + SHIFT + T", "Toggle virtual trackpad", "/usr/bin/tb323fu-trackpad-toggle")
o.bind("SUPER + SHIFT + Q", "Toggle tablet quick settings", "omarchy-shell -q shell toggle tb323fu.quicksettings")
o.bind("SUPER + SHIFT + S", "Toggle app switcher", "omarchy-shell -q shell toggle tb323fu.switcher")
o.bind("SUPER + SHIFT + R", "Toggle auto-rotation lock", "/usr/bin/tb323fu-autorotate-toggle")
o.bind("SUPER + SHIFT + F", "Cycle tablet refresh rate", "/usr/bin/tb323fu-refresh-cycle")

-- Start tablet background daemons when Hyprland comes up.
hl.on("hyprland.start", function()
  hl.exec_cmd("/usr/bin/tb323fu-screen-power ensure-lit")
  hl.exec_cmd("/usr/bin/tb323fu-hypr-autorotate")
  hl.exec_cmd("/usr/bin/tb323fu-osk-watcher")
  hl.exec_cmd("/usr/bin/tb323fu-touch-gestures")
  hl.exec_cmd("/usr/bin/hypridle -c /etc/tb323fu/hypridle.conf")
end)
