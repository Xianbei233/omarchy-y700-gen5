-- SPDX-License-Identifier: MIT
-- Non-blocking live-gesture actions for hyprgrass-0.57 on TB323FU.
-- Inspired by horriblename/hyprgrass extras/{brightnessctl,wpctl}.lua, but
-- runs shell commands asynchronously so Hyprland never stalls mid-swipe.

local M = {}

local function get_swipe_distance()
  local dist = nil
  if hl and type(hl.get_config) == "function" then
    dist = tonumber(hl.get_config("gestures.workspace_swipe_distance"))
  end
  if not dist or dist <= 0 then
    return 300
  end
  return dist
end

local function make_axis_action(opt, build_cmd)
  assert(
    opt and (opt.direction == "vertical" or opt.direction == "horizontal"),
    "hyprgrass extras: invalid direction, must be 'horizontal' or 'vertical'"
  )
  assert(
    opt.throttle_ms == nil or type(opt.throttle_ms) == "number",
    "hyprgrass extras: invalid throttle_ms, must be nil or number"
  )

  local axis = opt.direction == "vertical" and "y" or "x"
  local flip = opt.flip
  if flip == nil then
    flip = (opt.direction == "vertical")
  end
  local throttle_ms = opt.throttle_ms or 60

  local delta_accumulate = 0
  local last_update_time = 0

  return {
    start = function()
      delta_accumulate = 0
      last_update_time = 0
    end,
    update = function(ev)
      if not ev or not ev.delta or type(ev.delta[axis]) ~= "number" then
        return
      end
      delta_accumulate = delta_accumulate + ev.delta[axis]
      local now_ms = ev.time_ms or 0
      if last_update_time > 0 and (now_ms - last_update_time < throttle_ms) then
        return
      end
      local delta = delta_accumulate
      delta_accumulate = 0
      last_update_time = now_ms

      if math.abs(delta) < 0.001 then
        return
      end
      local change_abs = math.min(1.0, math.abs(delta / get_swipe_distance()))
      local pct = change_abs * 100
      if pct < 0.1 then
        return
      end
      -- hyprgrass reports downward delta.y as positive and upward as negative.
      -- With flip = true on vertical edges, swiping UP increases and DOWN decreases.
      local increase = flip and (delta < 0) or (delta > 0)
      local sign = increase and "+" or "-"
      os.execute(build_cmd(pct, sign))
    end,
    finish = function()
      delta_accumulate = 0
      last_update_time = 0
    end,
  }
end

---@param opt { direction: "vertical"|"horizontal", min_value?: number, flip?: boolean, throttle_ms?: number }
---@return { start: function, update: function, finish: function }
function M.brightness_action(opt)
  assert(
    opt.min_value == nil or type(opt.min_value) == "number",
    "brightness_action: invalid min_value, must be nil or number"
  )
  local min_value = string.format("%d%%", math.max(1, math.floor(opt.min_value or 2)))
  return make_axis_action(opt, function(pct, sign)
    return string.format(
      "brightnessctl set --min-value=%s %.2f%%%s >/dev/null 2>&1 &",
      min_value,
      pct,
      sign
    )
  end)
end

---@param opt { direction: "vertical"|"horizontal", max_volume?: number, flip?: boolean, throttle_ms?: number }
---@return { start: function, update: function, finish: function }
function M.volume_action(opt)
  assert(
    opt.max_volume == nil or type(opt.max_volume) == "number",
    "volume_action: invalid max_volume, must be nil or number"
  )
  local max_volume = opt.max_volume or 1.0
  return make_axis_action(opt, function(pct, sign)
    return string.format(
      "wpctl set-volume @DEFAULT_SINK@ --limit %.2f %.2f%%%s >/dev/null 2>&1 &",
      max_volume,
      pct,
      sign
    )
  end)
end

return M
