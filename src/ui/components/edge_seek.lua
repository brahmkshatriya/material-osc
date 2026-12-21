local edge_seek = {}
local theme = require "src.config.theme"

function edge_seek.new(services)
  local state, ui = services.state, services.ui
  local opts = services.config.opts
  local render = services.effects.render
  local timers = services.timers
  local step = math.max(1, tonumber(opts.seek_step_seconds) or 5)
  local zone_fraction = opts.seeking_zone_percentage / 100
  local step_label = string.format("%g", step)
  local service = {}

  local function modal_open()
    return state.update.open or state.context_menu.open or
      state.context_menu.pending_x ~= nil or state.playlist.open or
      state.chapter.open or state.subtitle.open or state.audio.open or
      state.settings.open
  end

  local function register_hitbox(side, bounds, amount)
    local name = "edge-seek-" .. side
    bounds.name = name
    bounds.enabled = opts.single_click_actions_enabled and not modal_open()
    bounds.on_click = function()
      mp.commandv("seek", tostring(amount), "relative")
      local visual = state.edge_seek[side]
      visual.feedback:snap(0)
      visual.feedback:set_target(1)
      timers:after(visual, "feedback_timer", 0.10, function()
        visual.feedback:set_target(0)
        render()
      end)
    end
    if side == "right" and opts.edge_hold_speed then
      -- holding the right side plays at the temporary speed, as on YouTube
      -- (a paused video too, until let go); a quick click still seeks
      local visual = state.edge_seek.right
      bounds.on_press = function()
        timers:after(visual, "hold_timer", 0.4, function()
          visual.holding = mp.get_property_bool("pause") and "paused" or "playing"
          mp.set_property_bool("pause", false)
          services.temporary_speed:activate()
        end)
      end
      bounds.on_cancel = function()
        timers:cancel(visual, "hold_timer")
        if visual.holding then services.temporary_speed:deactivate() end
        if visual.holding == "paused" then mp.set_property_bool("pause", true) end
        visual.holding = nil
      end
      bounds.on_release = function()
        local held = visual.holding
        bounds.on_cancel()
        if not held and ui.mouse_in(bounds) then bounds.on_click() end
      end
    end
    -- keep the zone's slot so controls registered after it stay on top
    if not state.input.hitboxes[name] then
      state.input.order[#state.input.order + 1] = name
    end
    state.input.hitboxes[name] = bounds
  end

  local function draw_side(ass, root, side, direction)
    local visual = state.edge_seek[side]
    local opacity = visual.opacity.value
    if opacity <= 0.001 and not visual.opacity:is_running() and
      not visual.slide:is_running() then return end
    -- a hold plays faster instead, so letting go won't seek
    if visual.holding then return end

    local dp = ui.dp
    local center_fraction = zone_fraction * 0.64
    local cx = root.x + root.w *
      (direction < 0 and center_fraction or 1 - center_fraction)
    local cy = root.y + root.h * 0.46
    local slide = visual.slide.value
    cx = cx + direction * dp(28) * (1 - slide)

    local icon = direction < 0 and "fast_rewind" or "fast_forward"
    local label = (direction < 0 and "-" or "+") .. step_label .. "s"
    local alpha = ui.alpha(opacity)
    local feedback = visual.feedback.value
    local icon_x = cx + direction * dp(14) * feedback
    local icon_size = 64 * (1 + 0.12 * feedback)
    ui.draw_icon(ass, icon_x, cy, icon, theme.colors.text, icon_size, alpha, true)

    if state.pip.active then return end

    local pill_h = dp(40)
    local pill_w = ui.text_width(label, 22) + dp(32)
    local pill_y = cy + dp(48)
    ui.draw_box(ass, cx - pill_w / 2, pill_y,
      cx + pill_w / 2, pill_y + pill_h, pill_h / 2,
      theme.colors.surface, ui.alpha(opacity * 0.90), true)
    ui.draw_text(ass, cx, pill_y + pill_h / 2, label, 22,
      theme.colors.text, alpha, ui.default_text_font, nil, nil, true)
  end

  function service:register(root)
    local zone_w = root.w * zone_fraction
    local zone_h = state.controller.bounds and
      math.max(0, state.controller.bounds.y1 - root.y) or root.h
    local top_inset = ui.edge_seek_top_inset()
    local active_height = math.max(0, zone_h - top_inset)
    local left = ui.Rect({
      x = root.x, y = root.y + top_inset, w = zone_w, h = active_height
    })
    local right = ui.Rect({
      x = root.x2 - zone_w, y = root.y + top_inset,
      w = zone_w, h = active_height
    })
    state.edge_seek.left.bounds, state.edge_seek.right.bounds = left, right
    register_hitbox("left", left, -step)
    register_hitbox("right", right, step)
  end

  function service:draw(ass, root)
    if modal_open() then return end
    draw_side(ass, root, "left", -1)
    draw_side(ass, root, "right", 1)
  end

  return service
end

return edge_seek
