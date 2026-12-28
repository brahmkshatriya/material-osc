local assdraw = require "mp.assdraw"
local msg = require "mp.msg"
local utils = require "mp.utils"

local script_source = debug.getinfo(1, "S").source
if script_source:sub(1, 1) == "@" then script_source = script_source:sub(2) end
local script_dir = script_source:match("^(.*)[/\\][^/\\]-$") or "."
package.path = utils.join_path(script_dir, "../?.lua") .. ";" ..
  utils.join_path(script_dir, "?.lua") .. ";" .. package.path

local config_schema = require "src.config.schema"
local config_watcher_module = require "src.services.config_watcher"
local theme = require "src.config.theme"
local opts = config_schema.defaults()
local option_defaults = config_schema.defaults()
local options_update_handler
local config_watcher
local normalize_option_values
do -- a block keeps these out of main.lua's 200-local limit
  -- accent_color=system follows the Windows accent color, read once per start
  local system_accent, opts_follow_system
  local function windows_accent()
    if system_accent then return system_accent end
    system_accent = option_defaults.accent_color
    if package.config:sub(1, 1) ~= "\\" then return system_accent end
    -- read in the background: mpv waits for scripts to load before opening its window
    mp.command_native_async({name = "subprocess", playback_only = false,
      capture_stdout = true, args = {"reg", "query",
        "HKCU\\Software\\Microsoft\\Windows\\DWM", "/v", "AccentColor"}}, function(_, result)
      local abgr = result and result.status == 0 and
        (result.stdout or ""):match("AccentColor%s+REG_DWORD%s+0x(%x+)")
      if not abgr then return end
      abgr = string.format("%08x", tonumber(abgr, 16))
      system_accent = "#" .. abgr:sub(7, 8) .. abgr:sub(5, 6) .. abgr:sub(3, 4)
      msg.verbose("accent_color follows the Windows accent: " .. system_accent)
      if opts_follow_system then
        opts.accent_color = system_accent
        if options_update_handler then options_update_handler({accent_color = true}) end
      end
    end)
    return system_accent
  end
  normalize_option_values = function(values)
    config_schema.normalize(values)
    local system = tostring(values.accent_color):lower() == "system"
    if values == opts then opts_follow_system = system end
    if system then values.accent_color = windows_accent() end
    return values
  end
end
-- mp.options' parser keeps whitespace inside key names, so "key = value"
-- lines are silently dropped; load the file with the watcher's parser and
-- let command-line script-opts win on top.
do
  local path = mp.find_config_file("script-opts/material-osc.conf")
  local file = path and io.open(path, "r")
  if file then
    local contents = file:read("*a")
    file:close()
    for name, value in pairs(config_watcher_module.parse(contents, opts)) do
      opts[name] = value
    end
  end
  local function apply_script_options(source)
    local changed = {}
    for key, value in pairs(source or {}) do
      local name = key:match("^material-osc-(.+)$")
      if name and opts[name] ~= nil then
        local decoded = config_watcher_module.decode_value(value, opts[name])
        if opts[name] ~= decoded then
          opts[name] = decoded
          changed[name] = true
        end
      end
    end
    return changed
  end
  apply_script_options(mp.get_property_native("options/script-opts"))
  mp.observe_property("options/script-opts", "native", function(_, value)
    local changed = apply_script_options(value)
    if next(changed) then
      normalize_option_values(opts)
      if config_watcher then config_watcher:preserve(changed) end
      if options_update_handler then options_update_handler(changed) end
    end
  end)
end
normalize_option_values(opts)
theme.refresh(opts)

local configured_hwdec = mp.get_property("hwdec", "no") or "no"
local configured_video_sync =
  mp.get_property("video-sync", "audio") or "audio"
local configured_force_window =
  mp.get_property("force-window", "no") or "no"
local configured_geometry = mp.get_property("geometry", "") or ""
local configured_auto_window_resize =
  mp.get_property_bool("auto-window-resize", true)
-- a window size set in mpv.conf means the user manages the window size
local configured_window_size = configured_geometry ~= ""
for _, name in ipairs({"autofit", "autofit-larger", "autofit-smaller"}) do
  if (mp.get_property(name, "") or "") ~= "" then configured_window_size = true end
end
local function should_force(setting, is_unconfigured)
  return setting == "yes" or (setting == "auto" and is_unconfigured)
end
local function apply_forced_mpv_options()
  mp.set_property("hwdec", opts.force_hwdec and "auto" or configured_hwdec)
  mp.set_property("video-sync",
    should_force(opts.force_display_resample, configured_video_sync == "audio") and
    "display-resample" or configured_video_sync)
  mp.set_property("force-window",
    should_force(opts.force_force_window, configured_force_window == "no") and
    "yes" or configured_force_window)
  mp.set_property("geometry",
    should_force(opts.force_geometry, configured_geometry == "") and
    "x66%" or configured_geometry)
  mp.set_property_bool("auto-window-resize",
    not should_force(opts.force_disable_auto_resize, not configured_window_size) and
    configured_auto_window_resize)
end
apply_forced_mpv_options()

local animation = require "src.core.animation"
local animation_coordinator_module = require "src.core.animation_coordinator"
local application_state = require "src.core.application_state"
local frame_runtime = require "src.core.frame_runtime"
local controller_module = require "src.core.controller"
local navigation_module = require "src.core.navigation"
local menu_keyboard_module = require "src.core.menu_keyboard"
local mpv_runtime_module = require "src.core.mpv_runtime"
local timers_module = require "src.core.timers"

local compose_module = require "src.ui.compose"
local context_menu_module = require "src.ui.components.context_menu"
local media_information_close_module =
  require "src.ui.components.media_information_close"
local update_dialog_module = require "src.ui.components.update_dialog"
local playback_indicator_module = require "src.ui.components.playback_indicator"
local temporary_speed_indicator_module =
  require "src.ui.components.temporary_speed_indicator"
local edge_seek_module = require "src.ui.components.edge_seek"
local seekbar_renderer_module = require "src.ui.components.seekbar_renderer"
local brand_logo_module = require "src.ui.brand_logo"
local loading_indicator = require "src.ui.loading_indicator"
local ui_renderer_module = require "src.ui.renderer"
local text_metrics_module = require "src.ui.text_metrics"
local tooltip_service_module = require "src.ui.tooltip_service"

local snapshot_module = require "src.services.snapshot"
local assets = require "src.services.assets"
local player_module = require "src.services.player"
local media_title_module = require "src.services.media_title"
local directory_playlist_module = require "src.services.directory_playlist"
local stream_quality_module = require "src.services.stream_quality"
local sponsorblock_module = require "src.services.sponsorblock"
local media_loader_module = require "src.services.media_loader"
local subtitle_loader_module = require "src.services.subtitle_loader"
local shader_loader_module = require "src.services.shader_loader"
local thumbnail_module = require "src.services.thumbnail_service"
local bookmark_service_module = require "src.services.bookmark_service"
local easter_egg_collection_module =
  require "src.services.easter_egg_collection"
local context_actions_module = require "src.services.context_actions"
local keybinding_hints_module = require "src.services.keybinding_hints"
local toast_service_module = require "src.services.toast"
local temporary_speed_module = require "src.services.temporary_speed"
local subtitle_position_module = require "src.services.subtitle_position"
local live_edge_module = require "src.services.live_edge"
local update_service_module = require "src.services.update_service"
local filesystem_module = require "src.platform.filesystem"
local http_module = require "src.platform.http"
local process_module = require "src.platform.process"
local platform_runtime = require "src.platform.runtime"
local dialogs_module = require "src.platform.dialogs"
local persistence_module = require "src.platform.persistence"

local process = process_module.new({mp = mp})
local filesystem = filesystem_module.new({
  mp = mp, utils = utils, process = process, runtime = platform_runtime
})
local http = http_module.new({process = process, runtime = platform_runtime})
local dialogs = dialogs_module.new({process = process, runtime = platform_runtime})
local persistence = persistence_module.new({filesystem = filesystem, utils = utils})
local timers = timers_module.new({mp = mp})
local media_title = media_title_module.new({
  mp = mp, process = process, utils = utils,
  runtime = platform_runtime, msg = msg,
  enabled = function() return opts.guessit end
})
media_title:register()

local manual_stream_quality_reload = false
-- Run before mpv's built-in ytdl hook, which uses priority 10.
mp.add_hook("on_load", 5, function()
  if manual_stream_quality_reload then
    manual_stream_quality_reload = false
    return
  end
  local path = mp.get_property("stream-open-filename", "") or
    mp.get_property("path", "") or ""
  if stream_quality_module.is_youtube_playlist(path) then
    local raw_options = mp.get_property_native("ytdl-raw-options") or {}
    if type(raw_options) ~= "table" then raw_options = {} end
    -- Preserve an explicit opt-out from mpv.conf or the command line.
    if raw_options["no-playlist"] == nil then
      local local_options = {}
      for key, value in pairs(raw_options) do local_options[key] = value end
      local_options["yes-playlist"] = ""
      mp.set_property_native(
        "file-local-options/ytdl-raw-options", local_options)
    end
  end
  if opts.youtube_quality == "auto" then return end
  if not stream_quality_module.supports_youtube(path) then return end
  local quality = opts.youtube_quality
  local format = "bestvideo[height<=" .. quality ..
    "]+bestaudio/best[height<=" .. quality .. "]"
  mp.set_property("file-local-options/ytdl-format", format)
end)

mp.set_property("osc", "no")

local controls_module = require "src.ui.components.controls"
local empty_state_module = require "src.ui.components.empty_state"
local popups_module = require "src.ui.components.popups"
local playlist_module = require "src.ui.components.playlist"

local function create_app(services)
  local state, ui = services.state, services.ui
  local controls, popups = controls_module.new(services), popups_module.new(services)
  local node = {
    no_video_since = nil,
    no_video_opacity = 0,
    playlist_empty = true,
    snapshot_revision = nil
  }
  node.video = controls.VideoSurface()
  node.empty_state = empty_state_module.new(services)
  node.youtube_actions = controls.YouTubeActions()
  node.playlist_controls =
    playlist_module.new(services, node.youtube_actions)
  node.seekbar = controls.SeekBar()
  node.controls = controls.ControlsRow()
  node.pip_control = controls.PipControl()
  node.window_drag_area = controls.WindowDragArea()
  node.window_controls = controls.WindowControls()
  node.controller = ui.Column({
    modifier = ui.Modifier():fillMaxWidth():padding({all = ui.dp(12)}):align({
      horizontal = "starting", vertical = "bottom"
    }):pointerArea({name = "controller-area"}),
    children = {node.playlist_controls, node.seekbar, node.controls}
  })
  node.tooltip = controls.TooltipHost()
  node.chapter = popups.ChapterDialogHost()
  node.settings = popups.SettingsDialogHost()
  node.context_menu = context_menu_module.new(services)
  node.media_information_close = media_information_close_module.new(services)
  node.update_dialog = update_dialog_module.new(services)
  node.edge_seek = edge_seek_module.new(services)
  node.temporary_speed = temporary_speed_indicator_module.new({
    state = state.temporary_speed,
    ui = ui,
    value = services.config.temporary_speed
  })
  local visibility

  function node:update(snapshot)
    local static_changed = self.snapshot_revision ~= snapshot._revision
    self.snapshot_revision = snapshot._revision
    self:update_video_presence(snapshot)
    self.youtube_actions:update(state.seek.position_pill_visible)
    self.controls:update(snapshot, static_changed)
    if static_changed then self.window_controls:update(snapshot) end
    if static_changed or state.playlist.open or
      state.playlist.animation:is_running() or
      state.playlist.controls_opacity:is_running() or
      self.playlist_controls.controls_opacity ~=
        state.playlist.controls_opacity.value or
      state.playlist.width_animation:is_running() or
      state.playlist.height_animation:is_running() then
      self.playlist_controls:update(snapshot)
    end
    local context_visible = state.context_menu.open or
      state.context_menu.pending_x ~= nil or
      state.context_menu.animation:is_running() or
      state.context_menu.animation.value > 0.001 or
      state.context_menu.width_animation:is_running() or
      state.context_menu.height_animation:is_running()
    local modal = state.update.open or context_visible or state.playlist.open or
      state.playlist.animation:is_running() or
      state.chapter.open or state.chapter.animation.value > 0.001 or
      state.settings.open or state.settings.animation.value > 0.001
    self.empty_state:update(self.empty_visible, self.empty_visible and not modal)
    self.tooltip:set_suppressed(
      self.playlist_empty or state.controller.opacity.value <= 0 or modal)
    self.chapter:update(snapshot)
    self.settings:update(snapshot)
    if context_visible then self.context_menu:update(snapshot) end
    self.media_information_close:update()
    if state.update.open then self.update_dialog:update(snapshot) end
  end

  function node:update_video_presence(snapshot)
    self.playlist_empty = (snapshot.playlist_count or 0) == 0
    self.empty_visible = self.playlist_empty and opts.show_empty_screen
    if self.playlist_empty or snapshot.video_present or state.media.loading then
      self.no_video_since = nil
      self.no_video_opacity = 0
    else
      self.no_video_since = self.no_video_since or mp.get_time()
      local elapsed = mp.get_time() - self.no_video_since
      self.no_video_opacity = ui.clamp((elapsed - 0.12) / 0.28, 0, 1) * 0.66
    end
  end

  function node:update_dynamic(snapshot)
    self:update_video_presence(snapshot)
    self.youtube_actions:update(state.seek.position_pill_visible)
    self.controls:update(snapshot, false)
  end

  function node:persistent_action_bounds(root)
    self.youtube_actions:update(state.seek.position_pill_visible)
    local action_size = ui.measure_node(self.youtube_actions, root)
    if action_size.h <= 0 then return nil end
    local controls_size = ui.measure_node(self.controls, root)
    local seekbar_size = ui.measure_node(self.seekbar, root)
    local playlist_size = ui.measure_node(self.playlist_controls, root)
    local playlist_y = root.y2 - ui.dp(12) - controls_size.h -
      seekbar_size.h - playlist_size.h
    return ui.Rect({
      x = root.x2 - ui.dp(12) - action_size.w,
      y = playlist_y + (playlist_size.h - action_size.h) / 2,
      w = action_size.w,
      h = action_size.h
    })
  end

  function node:update_interaction(snapshot)
    self:update_dynamic(snapshot)
    local playlist_visible, chapter_visible, settings_visible, context_visible =
      visibility()
    if playlist_visible or state.playlist.controls_opacity:is_running() or
      self.playlist_controls.controls_opacity ~=
        state.playlist.controls_opacity.value or
      state.playlist.width_animation:is_running() or
      state.playlist.height_animation:is_running() then
      self.playlist_controls:update(snapshot)
    end
    if chapter_visible then self.chapter:update(snapshot) end
    if settings_visible then self.settings:update(snapshot) end
    if context_visible then self.context_menu:update(snapshot, false) end
    local modal = state.update.open or playlist_visible or chapter_visible or
      settings_visible or context_visible
    self.empty_state:update(self.empty_visible, self.empty_visible and not modal)
    self.tooltip:set_suppressed(
      self.playlist_empty or state.controller.opacity.value <= 0 or modal)
    if state.update.open then self.update_dialog:update(snapshot) end
  end

  visibility = function()
    local playlist_visible =
      state.playlist.open or state.playlist.animation:is_running() or
      state.playlist.bounds ~= nil or state.playlist.handoff
    local chapter_visible =
      state.chapter.open or state.chapter.animation.value > 0.001
    local settings_visible =
      state.settings.open or state.settings.animation.value > 0.001
    local context_visible = state.context_menu.open or
      state.context_menu.pending_x ~= nil or
      state.context_menu.animation:is_running() or
      state.context_menu.animation.value > 0.001 or
      state.context_menu.width_animation:is_running() or
      state.context_menu.height_animation:is_running()
    return playlist_visible, chapter_visible, settings_visible, context_visible
  end

  local function modal_is_open()
    local playlist_visible, chapter_visible, settings_visible, context_visible =
      visibility()
    return state.update.open or playlist_visible or chapter_visible or
      settings_visible or context_visible or
      state.subtitle.open or state.subtitle.animation:is_running() or
      state.audio.open or state.audio.animation:is_running()
  end

  function node:draw_base(ass, root)
    if not self.playlist_empty then
      ui.draw_node(self.video, ass, root)
    end
    ui.draw_node(self.empty_state, ass, root)
    local playlist_visible, chapter_visible, settings_visible, context_visible =
      visibility()
    local pointer_x, pointer_y = state.pointer.x, state.pointer.y
    if playlist_visible or chapter_visible or settings_visible or
      context_visible then
      state.pointer.x, state.pointer.y = -1, -1
    end

    if state.pip.active then
      state.volume.popup_bounds, state.volume.button_bounds = nil, nil
      if state.controller.opacity.value > 0 then
        state.controller.bounds = ui.draw_node(self.pip_control, ass, root)
      else
        local size = ui.measure_node(self.pip_control, root)
        state.controller.bounds = ui.Rect({
          x = root.x2 - size.w, y = root.y2 - size.h,
          w = size.w, h = size.h
        })
      end
      state.pip.bounds = state.controller.bounds
    elseif self.playlist_empty then
      state.controller.bounds = nil
      state.volume.popup_bounds, state.volume.button_bounds = nil, nil
      state.edge_seek.left.bounds, state.edge_seek.right.bounds = nil, nil
    elseif state.controller.opacity.value > 0 then
      if ui.is_registering() and state.controller.opacity:is_running() then
        -- place the click areas where the controls come to rest, so they
        -- work while still sliding in; the visible draw then leaves them be
        state.controller.at_rest = true
        ui.draw_node(self.controller, assdraw.ass_new(), root)
        state.controller.at_rest = false
        ui.set_render_pass("base", "base", false)
        state.controller.bounds = ui.draw_node(self.controller, ass, root)
        ui.set_render_pass("base", "base", true)
      else
        state.controller.bounds = ui.draw_node(self.controller, ass, root)
      end
    else
      local size = ui.measure_node(self.controller, root)
      state.controller.bounds = ui.Rect({
        x = root.x, y = root.y2 - size.h, w = size.w, h = size.h
      })
      state.volume.popup_bounds, state.volume.button_bounds = nil, nil
    end
    if not state.pip.active then state.pip.bounds = nil end

    local show_window_controls = opts.window_controls == "yes" or
      (opts.window_controls == "auto" and
        (not state.snapshot.window_border or not state.snapshot.title_bar or
          state.snapshot.fullscreen))
    if show_window_controls then
      local controls_size = ui.measure_node(self.window_controls, root)
      ui.draw_node(self.window_drag_area, ass, root)
      state.window_controls.reveal_bounds = ui.Rect({
        x = root.x,
        y = root.y,
        w = root.w,
        h = math.max(controls_size.h, ui.edge_seek_top_inset())
      })
      -- Measure and register button hitboxes in the retained base pass, but
      -- render the buttons only in the interaction overlay while revealed.
      state.window_controls.bounds = ui.draw_node(
        self.window_controls, assdraw.ass_new(), root)
      self.window_controls:set_interactive(state.window_controls.visible)
    else
      state.window_controls.bounds, state.window_controls.reveal_bounds = nil, nil
      state.window_controls.hovered = false
      state.window_controls.visible = false
      state.window_controls.opacity:snap(0)
      self.window_controls:set_interactive(false)
    end
    state.pointer.x, state.pointer.y = pointer_x, pointer_y
  end

  function node:draw_dynamic(ass, root)
    if self.playlist_empty then
      if self.empty_visible then ui.draw_node(self.empty_state, ass, root) end
      return
    end
    -- before the controls, so ones drawn over a zone (the volume popup) get the click
    self.edge_seek:register(root)
    if opts.show_mini_seekbar then
      local duration = state.snapshot.duration or 0
      local opacity = 1 - ui.clamp(state.controller.opacity.value, 0, 1)
      if duration > 0 and opacity > 0.001 then
        local height = ui.dp(1)
        local progress = ui.clamp(
          (state.snapshot.position or 0) / duration, 0, 1)
        services.ui.draw_box(ass, root.x, root.y2 - height,
          root.x2, root.y2, 0, theme.colors.track,
          services.ui.alpha(opacity * 0.7), true)
        services.ui.draw_box(ass, root.x, root.y2 - height,
          root.x + root.w * progress, root.y2, 0, theme.colors.accent,
          services.ui.alpha(opacity), true)
      end
    end
    local pointer_x, pointer_y = state.pointer.x, state.pointer.y
    local volume_owns_pointer = state.volume.popup_bounds and
      ui.mouse_in(state.volume.popup_bounds)
    local modal_open = modal_is_open()
    if modal_open or volume_owns_pointer then
      state.pointer.x, state.pointer.y = -1, -1
    end
    if not state.pip.active and state.controller.opacity.value > 0 then
      if self.youtube_actions.bounds then
        self.youtube_actions:draw(ass, self.youtube_actions.bounds)
      end
      -- Keep seek hover previews above inline SponsorBlock actions when their
      -- bounds overlap, but do not let the seekbar react through the volume
      -- popup.
      if self.seekbar.bounds then self.seekbar:draw(ass, self.seekbar.bounds) end
      if volume_owns_pointer and not modal_open then
        state.pointer.x, state.pointer.y = pointer_x, pointer_y
      end
      self.controls:draw_dynamic(ass)
    elseif not state.pip.active then
      local bounds = self:persistent_action_bounds(root)
      if bounds then ui.draw_node(self.youtube_actions, ass, bounds) end
    end
    state.pointer.x, state.pointer.y = pointer_x, pointer_y
  end

  function node:draw_interaction(ass, root)
    local pointer_x, pointer_y = state.pointer.x, state.pointer.y
    local volume_owns_pointer = state.volume.popup_bounds and
      ui.mouse_in(state.volume.popup_bounds)
    -- A closing spring can cross zero and rebound before settling. Visual
    -- visibility follows that motion, but hover ownership must not: once a
    -- popup starts closing, immediately hand hover back to the controls below
    -- it and keep it there throughout the spring tail.
    local modal_open = modal_is_open()
    local window_controls_visible =
      state.window_controls.opacity.value > 0.001 or
      state.window_controls.opacity:is_running()
    if modal_open or volume_owns_pointer then
      state.pointer.x, state.pointer.y = -1, -1
    end
    if not state.pip.active and state.controller.opacity.value > 0 then
      if not self.playlist_empty then
        ui.draw_node(self.controller, ass, root)
      end
    elseif not state.pip.active and not self.playlist_empty then
      local bounds = self:persistent_action_bounds(root)
      if bounds then ui.draw_node(self.youtube_actions, ass, bounds) end
    end
    if state.window_controls.bounds and window_controls_visible and
      not modal_open then
      ui.draw_node(self.window_controls, ass, root)
    end
    state.pointer.x, state.pointer.y = pointer_x, pointer_y
    if not self.playlist_empty and volume_owns_pointer and not modal_open then
      self.controls:draw_volume_interaction(ass)
    end

    if not self.playlist_empty and self.no_video_opacity > 0 then
      local icon_size = math.min(root.w, root.h) * 0.34 / ui.dp(1)
      services.ui.draw_icon(ass, root.x + root.w / 2, root.y + root.h / 2,
        "music_note_2", theme.colors.text, icon_size,
        services.ui.alpha(self.no_video_opacity), true)
    end
    ui.draw_node(self.empty_state, ass, root)
    if self.playlist_empty then
      if state.playback_indicator.show_on_empty then
        services.playback_indicator:draw(ass, root)
      end
      return
    end
    -- show the loading indicator only once buffering lasts a second, so
    -- quick seeks don't flash it
    if state.snapshot.buffering then
      state.loading.buffering_since = state.loading.buffering_since or mp.get_time()
      if mp.get_time() - state.loading.buffering_since >= 1 then
        services.loading.draw(ass)
      end
    else
      state.loading.buffering_since = nil
    end
    services.playback_indicator:draw(ass, root)
    self.edge_seek:draw(ass, root)
    ui.draw_node(self.media_information_close, ass, root)
    if state.pip.active and state.controller.opacity.value > 0 then
      ui.draw_node(self.pip_control, ass, root)
    end
  end

  function node:draw_modal(ass, root)
    local pointer_x, pointer_y = state.pointer.x, state.pointer.y
    if state.input.keyboard_focus then
      state.pointer.x, state.pointer.y = -1, -1
    end
    state.input.drawing_keyboard_focus = true
    local playlist_visible, chapter_visible, settings_visible, context_visible =
      visibility()
    if playlist_visible then self.playlist_controls:draw_expanded(ass, root)
    elseif chapter_visible then ui.draw_node(self.chapter, ass, root)
    elseif settings_visible then ui.draw_node(self.settings, ass, root) end
    if context_visible then ui.draw_node(self.context_menu, ass, root) end
    if state.update.open then ui.draw_node(self.update_dialog, ass, root) end
    state.input.drawing_keyboard_focus = false
    state.pointer.x, state.pointer.y = pointer_x, pointer_y
    if not self.playlist_empty then self.temporary_speed:draw(ass, root) end
    -- Tooltips must be composed after modal content so popup controls can
    -- request them and the resulting surface stays visually above the popup.
    ui.draw_node(self.tooltip, ass, root)
  end

  function node:draw_layer(layer, ass, root)
    if layer == "base" then return self:draw_base(ass, root) end
    if layer == "dynamic" then return self:draw_dynamic(ass, root) end
    if layer == "interaction" then return self:draw_interaction(ass, root) end
    if layer == "modal" then return self:draw_modal(ass, root) end
  end

  function node:needs_continuous_render()
    return self.empty_visible or
      (self.no_video_since ~= nil and self.no_video_opacity < 0.66)
  end

  function node:has_visible_overlay()
    if state.pip.active then return true end
    if state.sponsorblock.prompt or
      state.sponsorblock.actions_opacity.value > 0.001 or
      state.sponsorblock.actions_opacity:is_running() then return true end
    if not self.playlist_empty and opts.show_mini_seekbar and
      (state.snapshot.duration or 0) > 0 and
      state.controller.opacity.value < 0.999 then
      return true
    end
    if state.snapshot.buffering or self.empty_visible or
      self.no_video_opacity > 0 or
      (not self.playlist_empty and (
        state.controller.opacity.value > 0.001 or
        state.playback_indicator.opacity.value > 0.001 or
        state.edge_seek.left.opacity.value > 0.001 or
        state.edge_seek.right.opacity.value > 0.001)) or
      state.tooltip.opacity.value > 0.001 or state.update.open or
      (not self.playlist_empty and (
        state.temporary_speed.active or self.media_information_close.visible)) then
      return true
    end
    if state.context_menu.open or state.context_menu.pending_x ~= nil or
      state.context_menu.animation.value > 0.001 then
      return true
    end
    for _, name in ipairs({"playlist", "chapter", "subtitle", "audio", "settings"}) do
      if state[name].open or state[name].animation.value > 0.001 then return true end
    end
    return false
  end

  return node
end

local asset_paths = assets.initialize({
  script_dir = script_dir,
  filesystem = filesystem,
  msg = msg
})

local overlay_layers = {}
local performance = os.getenv("MATERIAL_OSC_PROFILE") and {
  full_frames = 0,
  visual_frames = 0,
  dynamic_frames = 0,
  interaction_frames = 0,
  overlay_updates = 0,
  bytes = 0
} or nil
for index, name in ipairs({"base", "dynamic", "interaction", "modal"}) do
  local overlay = mp.create_osd_overlay("ass-events")
  overlay.z = 1000 + index
  overlay_layers[name] = {
    overlay = overlay,
    active = false,
    presented_res_x = nil,
    presented_res_y = nil
  }
end
local render

local runtime = application_state.new({
  opts = opts,
  animation = animation,
  now_ms = function() return mp.get_time() * 1000 end
})
local live_edge = live_edge_module.new({
  mp = mp,
  offset = function() return opts.live_edge_offset_seconds end,
  known_live = function() return runtime.ytdl.is_live == true end
})
local subtitle_position = subtitle_position_module.new({
  mp = mp,
  animation = animation,
  enabled = opts.adjust_subtitle_position
})

local thumbnail_service
local draw_thumbnail_preview

local effects = frame_runtime.effects.new({runtime = runtime, msg = msg})
local enqueue_effect = function(...) return effects:enqueue(...) end

local lerp = animation.lerp
local smooth_step = animation.smooth_step
local ui_renderer = ui_renderer_module.new({runtime = runtime, opts = opts})
local clamp = function(value, minimum, maximum)
  return ui_renderer:clamp(value, minimum, maximum)
end
local dp = function(value) return ui_renderer:dp(value) end
local edge_seek_top_inset = function() return dp(64) end

local text_metrics = text_metrics_module.new({
  dp = dp,
  scale_font = function(value) return ui_renderer:scale_font(value) end,
  default_size = 24
})
local truncate_utf8 = text_metrics.truncate
local text_intrinsic_width = text_metrics.width
local truncate_utf8_to_width = text_metrics.truncate_to_width

local configured_volume_max = mp.get_property_number("volume-max", 100) or 100
local max_volume_percentage = math.max(100, opts.max_volume_percentage > 0 and
  opts.max_volume_percentage or configured_volume_max)
mp.set_property_number("volume-max", max_volume_percentage)

local ass_color = function(hex) return ui_renderer:ass_color(hex) end
local ass_alpha_for_opacity = function(opacity) return ui_renderer:alpha(opacity) end

local pointer = frame_runtime.pointer.new(runtime)
local mouse_in = function(box)
  if pointer:contains(box) then return true end
  if not runtime.input.drawing_keyboard_focus then return false end
  local focused = runtime.input.hitboxes[runtime.input.keyboard_focus]
  if not focused then return false end
  local x, y = focused.x1 + focused.w / 2, focused.y1 + focused.h / 2
  return x >= box.x1 and x <= box.x2 and y >= box.y1 and y <= box.y2
end
local hitbox_at_cursor = function() return pointer:hitbox_at_cursor() end

local player = player_module.new({
  runtime = runtime, mp = mp, clamp = clamp,
  render = function() render(false, "dynamic") end
})
local format_time = function(value) return player:format_time(value) end
-- precise seeking services, kept in one table: the main chunk is close to
-- Lua's limit of 200 local variables
local precise = {}
precise.seek = require("src.services.precise_seek").new({
  mp = mp, runtime = runtime, opts = opts,
  render = function() render(false) end,
  render_dynamic = function() render(true, "dynamic") end
})
precise.strip = require("src.services.precise_strip").new({
  mp = mp, utils = utils, msg = msg,
  render = function() render(true, "dynamic") end
})
local chapter_name_at = function(value) return player:chapter_at(value) end
local seek_pos_from_mouse = function(box) return player:seek_position(box) end
local seek_to_pos = function(value) return player:seek(value) end

local menu_keyboard
local navigation = navigation_module.new({
  runtime = runtime, mp = mp, dp = dp, opts = opts,
  render = function() if render then render() end end
})
local function set_dialog_open(name, open)
  if not open and menu_keyboard then menu_keyboard:reset(name) end
  navigation:set_dialog_open(name, open)
end
local function set_chapter_dialog_open(open) set_dialog_open("chapter", open) end
local function set_playlist_dialog_open(open) set_dialog_open("playlist", open) end
local function set_subtitle_dialog_open(open) set_dialog_open("subtitle", open) end
local function set_audio_dialog_open(open) set_dialog_open("audio", open) end
local function set_settings_dialog_open(open) set_dialog_open("settings", open) end
local function set_settings_page(page) navigation:set_settings_page(page) end
local function toggle_subtitles() navigation:toggle_subtitles() end
local function cycle_subtitle(direction) navigation:cycle_subtitle(direction) end

local function set_context_close_anchor(click_x, click_y)
  local bounds = runtime.context_menu.bounds
  if bounds and click_x and click_y then
    runtime.context_menu.close_x = clamp(click_x, bounds.x1, bounds.x2)
    runtime.context_menu.close_y = clamp(click_y, bounds.y1, bounds.y2)
  else
    runtime.context_menu.close_x, runtime.context_menu.close_y = nil, nil
  end
end

local function close_context_menu(click_x, click_y)
  if not runtime.context_menu.open and
    not runtime.context_menu.pending_x then return end
  local was_switching = runtime.context_menu.pending_x ~= nil
  runtime.context_menu.pending_x, runtime.context_menu.pending_y = nil, nil
  if click_x and click_y then
    set_context_close_anchor(click_x, click_y)
  elseif not was_switching then
    set_context_close_anchor(nil, nil)
  end
  runtime.context_menu.open = false
  if menu_keyboard then menu_keyboard:reset("context_menu") end
  mp.disable_key_bindings("material-osc-context-menu")
  if render then render() end
end

local function open_context_menu(x, y)
  if not opts.context_menu then return end
  if runtime.update.open then return end
  if runtime.context_menu.open or runtime.context_menu.pending_x then
    runtime.context_menu.pending_x, runtime.context_menu.pending_y = x, y
    set_context_close_anchor(x, y)
    runtime.context_menu.open = false
    runtime.context_menu.animation:set_target(0, mp.get_time(), 0.10)
    mp.enable_key_bindings("material-osc-context-menu")
    if render then render() end
    return
  end
  navigation:close_others(nil)
  navigation:cancel_pointer_gestures()
  runtime.context_menu.open = true
  runtime.context_menu.x, runtime.context_menu.y = x, y
  runtime.context_menu.pending_x, runtime.context_menu.pending_y = nil, nil
  runtime.context_menu.close_x, runtime.context_menu.close_y = nil, nil
  mp.enable_key_bindings("material-osc-context-menu")
  if render then render() end
end

menu_keyboard = menu_keyboard_module.new({
  runtime = runtime,
  render = function() if render then render() end end
})

local toast_service = toast_service_module.new({
  mp = mp,
  render = function()
    if render then render(false, "interaction") end
  end
})
local subtitle_loader = subtitle_loader_module.new({
  dialogs = dialogs,
  render = function(...) return render(...) end
})
local open_subtitle_file_picker = subtitle_loader.open_file_picker
local open_subtitle_link_picker = subtitle_loader.open_link_picker
local open_secondary_subtitle_file_picker = subtitle_loader.open_secondary_file_picker
local open_secondary_subtitle_link_picker = subtitle_loader.open_secondary_link_picker
local shader_loader = shader_loader_module.new({
  mp = mp, msg = msg,
  filesystem = filesystem, http = http, dialogs = dialogs,
  toast = toast_service,
  render = function(...) return render(...) end
})
local media_loader = media_loader_module.new({
  dialogs = dialogs,
  render = function(...) return render(...) end
})

local controller
local playback_indicator
local bookmark_service = bookmark_service_module.new({
  mp = mp, format_time = format_time, persistence = persistence,
  toast = toast_service,
  render = function(...) return render(...) end,
  set_input_active = function(active)
    runtime.controller.input_suppressed = active
    if runtime.timers.hide then
      runtime.timers.hide:kill()
      runtime.timers.hide = nil
    end
    if controller then
      if active then controller:animate_visibility(false)
      else controller:show() end
    elseif render then
      runtime.controller.visible = not active
      runtime.controller.opacity:set_target(active and 0 or 1, mp.get_time(), 0.18)
      runtime.controller.reveal:set_target(active and 0 or 1, mp.get_time())
      render()
    end
  end
})
local easter_egg_collection = easter_egg_collection_module.new({
  mp = mp,
  persistence = persistence
})
local context_actions = context_actions_module.new({
  mp = mp, msg = msg, format_time = format_time,
  bookmarks = bookmark_service, opts = opts, properties = runtime.properties,
  filesystem = filesystem, http = http,
  process = process, runtime = platform_runtime,
  toast = toast_service,
  render = function(...) return render(...) end
})

local stream_quality = stream_quality_module.new({
  runtime = runtime, utils = utils,
  http = http, process = process,
  toast = toast_service,
  render = function(...) return render(...) end,
  set_settings_page = set_settings_page,
  before_quality_reload = function()
    manual_stream_quality_reload = true
  end
})
local sponsorblock_service = sponsorblock_module.new({
  runtime = runtime,
  opts = opts,
  utils = utils,
  mp = mp, persistence = persistence,
  http = http,
  timers = timers,
  toast = toast_service,
  youtube_url = function() return runtime.ytdl.url end,
  render = function() if render then render(false) end end
})
sponsorblock_service:register_bindings()
local directory_playlist = directory_playlist_module.new({
  mp = mp, filesystem = filesystem, platform_runtime = platform_runtime,
  opts = opts
})
local function select_stream_quality(item) stream_quality:select(item) end
local function attach_ytdl_caption(item) stream_quality:attach_caption(item) end


local is_buffering = function() return player:is_buffering() end
local preview_seek_to_mouse = function(box) return player:preview_seek(box) end

local draw_box = function(...) return ui_renderer:draw_box(...) end
local draw_round_box = function(...) return ui_renderer:draw_round_box(...) end
local draw_connected_pill_segment = function(...)
  return ui_renderer:draw_connected_pill_segment(...)
end
local draw_rect = function(...) return ui_renderer:draw_rect(...) end
local draw_boxes = function(...) return ui_renderer:draw_boxes(...) end
local draw_text = function(...) return ui_renderer:draw_text(...) end
local draw_shadowed_text = function(...) return ui_renderer:draw_shadowed_text(...) end
local draw_icon = function(...) return ui_renderer:draw_icon(...) end
local brand_logo = brand_logo_module.new({
  ass_color = function(color) return ui_renderer:ass_color(color) end,
  fade_alpha = function(value) return ui_renderer:fade_alpha(value) end,
  color = function() return theme.colors.accent end,
  now_ms = function() return mp.get_time() * 1000 end
})
local function draw_brand_logo(...)
  return brand_logo:draw(...)
end

local draw_loading = loading_indicator[
  opts.loading_indicator == "spinner" and "new_spinner" or "new"
]({
  started_ms = function() return runtime.loading.started_ms end,
  viewport = function() return runtime.viewport end,
  dp = dp,
  color = function() return ass_color(theme.colors.accent) end,
  alpha = ass_alpha_for_opacity
})

local draw_seekbar

local default_text_font = ui_renderer.default_text_font
local icon_text_size = ui_renderer.icon_text_size
local normal_text_size = ui_renderer.normal_text_size

thumbnail_service, draw_thumbnail_preview = thumbnail_module.new({
  thumbnail_state = runtime.thumbnail, viewport = runtime.viewport,
  get_snapshot = function() return runtime.snapshot end,
  utils = utils, msg = msg, dp = dp, clamp = clamp,
  format_time = format_time, chapter_name_at = chapter_name_at,
  sponsorblock_preview_at = function(position)
    return sponsorblock_service:preview_at(position)
  end,
  enqueue_effect = enqueue_effect,
  render = function(...) return render(...) end,
  draw_box = function(...) return draw_box(...) end,
  draw_text = function(...) return draw_text(...) end,
  text_intrinsic_width = text_intrinsic_width,
  truncate_utf8_to_width = truncate_utf8_to_width,
  presence = function() return runtime.seek.preview_opacity.value end
})
draw_seekbar = seekbar_renderer_module.new({
  runtime = runtime, opts = opts, dp = dp, clamp = clamp,
  mouse_in = mouse_in, draw_rect = draw_rect, draw_box = draw_box,
  draw_boxes = draw_boxes,
  draw_polygon = function(...) return ui_renderer:draw_polygon(...) end,
  seek_pos_from_mouse = seek_pos_from_mouse,
  draw_thumbnail_preview = draw_thumbnail_preview,
  sponsorblock_category_style = sponsorblock_module.category_style,
  sponsorblock_should_render = function(category)
    return sponsorblock_service:should_render_segment(category)
  end,
  enqueue_effect = enqueue_effect, thumbnail_service = thumbnail_service,
  precise_seek = precise.seek, draw_text = draw_text,
  text_width = text_intrinsic_width, draw_icon = draw_icon,
  precise_strip = opts.precise_strip and precise.strip or nil
})

local keybinding_hints = keybinding_hints_module.new({
  bindings = function()
    return mp.get_property_native("input-bindings",
      runtime.properties["input-bindings"] or {}) or {}
  end,
  now = function() return mp.get_time() end
})
local tooltip_service = tooltip_service_module.new({
  runtime = runtime, dp = dp, clamp = clamp,
  enabled = function() return opts.tooltip end,
  delay = 0.65,
  text_width = text_intrinsic_width,
  keybinding_hints = keybinding_hints
})
local function request_tooltip(...) return tooltip_service:request(...) end
local compose = compose_module.new({
  runtime = runtime, dp = dp, mouse_in = mouse_in,
  draw_box = draw_box,
  draw_connected_pill_segment = draw_connected_pill_segment,
  draw_icon = draw_icon, draw_text = draw_text,
  text_intrinsic_width = text_intrinsic_width,
  request_tooltip = request_tooltip,
  default_text_font = default_text_font,
  icon_text_size = icon_text_size, normal_text_size = normal_text_size
})
local Rect, Modifier = compose.Rect, compose.Modifier
local apply_modifier_size, measure_node = compose.apply_modifier_size, compose.measure_node
local content_bounds = compose.content_bounds
local draw_node = compose.draw_node
local set_render_pass, is_render_pass =
  compose.set_render_pass, compose.is_render_pass
local IconButton, TextItem = compose.IconButton, compose.TextItem
local Visibility, Row, Column, Pill =
  compose.Visibility, compose.Row, compose.Column, compose.Pill
local ConnectedPill = compose.ConnectedPill
local updater = update_service_module.new({
  state = runtime, mp = mp, utils = utils, msg = msg,
  filesystem = filesystem, http = http, persistence = persistence,
  toast = toast_service,
  script_path = script_source, font_dir = asset_paths.release_font_dir,
  render = function() if render then render() end end
})
local services = {
  state = runtime,
  timers = timers,
  updater = updater,
  bookmarks = bookmark_service,
  easter_eggs = easter_egg_collection,
  context_actions = context_actions,
  menu_items = (function()
    local builder = require("src.services.menu_builder").new({
      mp = mp, utils = utils, msg = msg,
      format_key = keybinding_hints_module.label
    })
    -- read the menu and announce it to other scripts right away
    builder:start()
    return require("src.services.menu_items").new({
      mp = mp, msg = msg, builder = builder, actions = context_actions
    })
  end)(),
  precise_seek = precise.seek,
  sponsorblock = sponsorblock_service,
  toast = toast_service,
  close_context_menu = close_context_menu,
  config = {
    opts = opts,
    tooltip_delay = function() return tooltip_service:current_delay() end,
    tooltip_slide_distance = tooltip_service.slide_distance,
    max_volume_percentage = max_volume_percentage,
    temporary_speed = function() return opts.temporary_speed end
  },
  platform = {
    msg = msg, filesystem = filesystem, process = process,
    runtime = platform_runtime
  },
  effects = {
    render = function() return render(false, "interaction") end,
    render_all = function() return render(false) end,
    enqueue = enqueue_effect
  },
  ui = {
    dp = dp, clamp = clamp, smooth_step = smooth_step, lerp = lerp,
    now = function() return mp.get_time() end,
    dpi_scale = function() return ui_renderer:dpi_scale() end,
    edge_seek_top_inset = edge_seek_top_inset,
    alpha = ass_alpha_for_opacity, draw_rect = draw_rect, draw_box = draw_box,
    draw_round_box = draw_round_box,
    draw_icon = draw_icon, draw_brand_logo = draw_brand_logo,
    toggle_brand_logo = function() return brand_logo:toggle() end,
    draw_text = draw_text, draw_seekbar = draw_seekbar,
    draw_shadowed_text = draw_shadowed_text,
    -- controls_animation "slide": the controls slide in and out
    sliding = function()
      return opts.controls_animation == "slide" and not runtime.controller.at_rest
    end,
    -- controls_animation "grow": a group of controls (bounds) grows from a
    -- dot where it rests, into a circle at its end nearest the window edge
    -- (anchor "left" or "right"), and a pill then stretches out from there.
    -- A part joined to the pill's far end (trailing: its width, like the
    -- time pill's cached time) then slides out from under it. Only the
    -- drawing changes, so the click areas stay where they rest
    grow = function(bounds, anchor, progress, draw, trailing)
      if opts.controls_animation ~= "grow" or runtime.controller.at_rest or
        progress >= 0.999 or not bounds or bounds.h <= 0 then
        return draw()
      end
      trailing = trailing or 0
      local h = bounds.h
      local w = math.max(bounds.w - trailing, h)
      -- with a trailing part, the pill takes the first 70% and the part
      -- slides out over the last half
      local slid = 1
      if trailing > 0 then
        slid = clamp((progress - 0.5) / 0.5, 0, 1)
        progress = clamp(progress / 0.7, 0, 1)
      end
      -- a round button spends the whole animation growing, a pill about a
      -- third of it before stretching
      local split = math.max(0.3, h / w)
      local grown = clamp(progress / split, 0, 1)
      local stretched = split < 1 and
        clamp((progress - split) / (1 - split), 0, 1) or 1
      local direction = anchor == "right" and -1 or 1
      local end_x = anchor == "right" and bounds.x2 - h / 2 or bounds.x + h / 2
      local center_y = bounds.y + h / 2
      local reach = h / 2 + (w - h) * stretched
      local near = end_x - direction * h / 2 * grown
      local far = end_x + direction * (h / 2 * grown + (w - h) * stretched)
      local x1, x2 = math.min(near, far), math.max(near, far)
      local area = {x1 = x1, y1 = center_y - h / 2 * grown,
        x2 = x2, y2 = center_y + h / 2 * grown}
      -- the trailing part's inner end keeps hugging the pill's far end
      -- (rest_far at rest), so none of it is under the see-through pill;
      -- its outer end slides out, and its text shows only past the pill
      local rest_far = end_x + direction * (w - h / 2)
      local join = rest_far - direction * h / 2
      local follow = far - rest_far
      local shift = follow - direction * (1 - slid) * (trailing + h / 2)
      local trailing_text_area = {
        x1 = direction > 0 and far or bounds.x, y1 = bounds.y,
        x2 = direction > 0 and bounds.x2 or far, y2 = bounds.y2}
      local saved_transform, saved_fade = ui_renderer.transform, ui_renderer.no_fade
      ui_renderer.transform = {
        -- a box's new place, how much its corners shrink, and its clip
        box = function(_, bx1, by1, bx2, by2)
          if trailing > 0 and
            direction * ((direction > 0 and bx1 or bx2) - join) >= -0.5 then
            if direction > 0 then return bx1 + follow, by1, bx2 + shift, by2, 1 end
            return bx1 + shift, by1, bx2 + follow, by2, 1
          end
          return math.max(bx1, x1), center_y + (by1 - center_y) * grown,
            math.min(bx2, x2), center_y + (by2 - center_y) * grown, grown
        end,
        -- a text's scale, new x and clip: an icon grows once the pill's
        -- edge has passed its center, so it stays inside the pill; other
        -- text is uncovered by the pill
        text = function(_, x, icon)
          if trailing > 0 and direction * (x - rest_far) >= 0 then
            return 1, x + shift, trailing_text_area
          end
          if not icon then return 1, x, area end
          return grown *
            clamp((reach - math.abs(x - end_x)) / (h / 2), 0, 1), x
        end
      }
      ui_renderer.no_fade = true
      draw()
      ui_renderer.transform, ui_renderer.no_fade = saved_transform, saved_fade
    end,
    without_fade = function(draw)
      if opts.controls_animation == "fade" then return draw() end
      ui_renderer.no_fade = true
      draw()
      ui_renderer.no_fade = nil
    end,
    -- shows the seekbar (area: its x1 and x2) spreading out sideways from
    -- where the pointer was as the controller shows (from the playback
    -- position without a pointer) and drawing back in as it hides. A
    -- rectangle clip costs mpv next to nothing (circle masks made the
    -- controls stutter, and soft edges meant drawing the bar several times)
    reveal = function(area, draw)
      -- hiding keeps the slide's pace, so it's gone when the controls are
      local progress = math.min(clamp(runtime.controller.opacity.value, 0, 1),
        runtime.controller.reveal.value)
      if progress >= 0.999 or opts.controls_animation == "fade" then
        return draw()
      end
      local cx = runtime.controller.reveal_x
      if not cx then
        local duration = runtime.snapshot.duration or 0
        local ratio = duration > 0 and
          clamp((runtime.snapshot.position or 0) / duration, 0, 1) or 0.5
        cx = area.x1 + (area.x2 - area.x1) * ratio
      end
      -- grow only until the seekbar's far end is covered, so the whole
      -- animation is visible motion
      local spread = progress *
        (math.max(math.abs(area.x1 - cx), math.abs(area.x2 - cx)) + dp(14))
      local x1 = math.floor(cx - spread + 0.5)
      local x2 = math.floor(cx + spread + 0.5)
      if x2 <= x1 then return end
      ui_renderer.clip_override =
        string.format("%d,0,%d,%d", x1, x2, runtime.viewport.h)
      ui_renderer.no_fade = true
      draw()
      ui_renderer.clip_override, ui_renderer.no_fade = nil, nil
    end,
    push_clip = function(bounds) ui_renderer:push_clip(bounds) end,
    pop_clip = function() ui_renderer:pop_clip() end,
    draw_loading = draw_loading, mouse_in = mouse_in,
    truncate_utf8 = truncate_utf8,
    truncate_to_width = truncate_utf8_to_width, format_time = format_time,
    text_width = text_intrinsic_width,
    default_text_font = default_text_font, Modifier = Modifier, Rect = Rect,
    apply_modifier_size = apply_modifier_size, measure_node = measure_node,
    content_bounds = content_bounds,
    draw_node = draw_node, IconButton = IconButton, TextItem = TextItem,
    Visibility = Visibility, Row = Row, Column = Column, Pill = Pill,
    ConnectedPill = ConnectedPill,
    request_tooltip = request_tooltip,
    set_render_pass = set_render_pass,
    is_render_pass = is_render_pass,
    is_registering = compose.is_registering
  },
  player = {
    snapshot = function() return runtime.snapshot end,
    preview_seek_to_mouse = preview_seek_to_mouse,
    seek_pos_from_mouse = seek_pos_from_mouse, seek_to_pos = seek_to_pos,
    select_stream_quality = select_stream_quality,
    open_media_files = media_loader.open_files,
    open_media_link = media_loader.open_link,
    append_media_files = media_loader.append_files,
    append_media_link = media_loader.append_link,
    sort_playlist = function(mode) directory_playlist:sort(mode) end,
    open_subtitle_file_picker = open_subtitle_file_picker,
    open_subtitle_link_picker = open_subtitle_link_picker,
    open_secondary_subtitle_file_picker = open_secondary_subtitle_file_picker,
    open_secondary_subtitle_link_picker = open_secondary_subtitle_link_picker,
    open_shader_file_picker = shader_loader.open_file_picker,
    open_shader_link_picker = shader_loader.open_link_picker,
    remove_shader = shader_loader.remove,
    clear_shaders = shader_loader.clear,
    attach_ytdl_caption = attach_ytdl_caption
  },
  navigation = {
    set_playlist_open = set_playlist_dialog_open,
    set_chapter_open = set_chapter_dialog_open,
    set_subtitle_open = set_subtitle_dialog_open,
    set_audio_open = set_audio_dialog_open,
    set_settings_open = set_settings_dialog_open,
    set_settings_page = set_settings_page,
    toggle_subtitles = toggle_subtitles, cycle_subtitle = cycle_subtitle
  }
}
services.keybinding_hints = keybinding_hints
playback_indicator = playback_indicator_module.new({
  state = runtime.playback_indicator, mp = mp, ui = services.ui,
  timers = timers,
  render = function() render() end
})
toast_service:bind(playback_indicator)
services.playback_indicator = playback_indicator
services.loading = {draw = draw_loading}
services.resume_notice = require("src.services.resume_notice").new({
  mp = mp, opts = opts, indicator = playback_indicator, format_time = format_time,
  render = function() if render then render() end end
})
-- audio settings at start (from mpv.conf, else mpv's defaults), for reset
services.audio_defaults = {
  delay = mp.get_property_number("audio-delay", 0),
  device = mp.get_property("audio-device", "auto")
}
local temporary_speed = temporary_speed_module.new({
  state = runtime.temporary_speed,
  mp = mp,
  value = function() return opts.temporary_speed end,
  render = function()
    if render then render(false, "interaction") end
  end
})
services.temporary_speed = temporary_speed
services.subtitle_position = subtitle_position
-- subtitle style at start (from mpv.conf, else mpv's defaults), for reset
services.subtitle_defaults = {
  delay = mp.get_property_number("sub-delay", 0),
  font_size = mp.get_property_number("sub-font-size", 38),
  border = mp.get_property_number("sub-outline-size", 1.65),
  color = mp.get_property("sub-color", "#FFFFFFFF"),
  font = mp.get_property("sub-font", "sans-serif"),
  secondary_position = mp.get_property_number("secondary-sub-pos", 0)
}
local app = create_app(services)

local snapshot_reader = snapshot_module.cached_reader({
  runtime = runtime, format_time = format_time,
  friendly_quality_label = stream_quality_module.quality_label,
  max_volume_percentage = max_volume_percentage, is_buffering = is_buffering,
  properties = runtime.properties
})
local function read_player_snapshot() return snapshot_reader:read() end
local runtime_host
local function cursor_never_hides()
  return math.max(0, tonumber(opts.mouse_timeout) or 0) <= 0
end
local animation_coordinator = animation_coordinator_module.new({
  runtime = runtime, mouse_in = mouse_in, tooltip = tooltip_service,
  empty_state_visible = function() return app.empty_visible end,
  horizontal_volume = function()
    return opts.volume_slider == "horizontal" and not runtime.controller.compact
  end,
  show_window_controls_with_controller = function()
    return opts.show_on_mouse_move
  end,
  single_click_actions_enabled = function()
    return opts.single_click_actions_enabled
  end,
  seeking_zone_fraction = function()
    return opts.seeking_zone_percentage / 100
  end,
  edge_seek_top_inset = edge_seek_top_inset,
  hide_cursor = function()
    runtime_host:set_cursor_autohide(cursor_never_hides() and "no" or "always")
  end,
  needs_display_rate = function()
    return subtitle_position:is_running() or runtime.snapshot.buffering or
      runtime.ytdl.caption_loading_id ~= nil or brand_logo:is_animating()
  end
})
local function update_animation_targets(now)
  animation_coordinator:update(now)
end

precise.seek.on_active_changed = function(active)
  if runtime_host then runtime_host:set_wheel_enabled(not active) end
  if not active then
    precise.strip:clear()
    runtime.seek.precise.strip_bounds = nil
    runtime.seek.precise.strip_area = nil
    runtime.seek.precise.close_bounds = nil
  end
end
runtime_host = mpv_runtime_module.new({
  state = runtime, mp = mp, navigation = navigation, opts = opts,
  precise_seek = precise.seek,
  context_menu_enabled = function() return opts.context_menu end,
  menu_keyboard = menu_keyboard,
  playback_indicator = playback_indicator,
  live_edge = live_edge,
  stream_quality = stream_quality,
  sponsorblock = sponsorblock_service,
  directory_playlist = directory_playlist,
  bookmarks = bookmark_service,
  temporary_speed = temporary_speed,
  close_context_menu = close_context_menu,
  open_context_menu = open_context_menu,
  set_settings_open = set_settings_dialog_open,
  set_playlist_open = set_playlist_dialog_open,
  controller = function() return controller end,
  render = function() render() end,
  render_cached = function() render(false) end,
  render_dynamic = function() render(false, "dynamic") end,
  render_continuous = function()
    render(false, animation_coordinator:render_mode())
  end,
  animation_interval = function(base)
    return animation_coordinator:recommended_interval(base)
  end,
  update_cached_property = function(name, value)
    snapshot_reader:update(name, value)
  end,
  property_changed = function(name, value)
    if performance then
      local key = "property_" .. name
      performance[key] = (performance[key] or 0) + 1
    end
    if name == "window-maximized" and value == true and
      runtime.pip.active and services.pip and
      services.pip.exit_for_window_state then
      services.pip.exit_for_window_state("maximized")
    end
  end,
  needs_continuous_render = function()
    local animation_running = animation_coordinator:is_running()
    local tooltip_running = tooltip_service:needs_frames(mp.get_time())
    local app_running = app:needs_continuous_render()
    local subtitles_moving = subtitle_position:is_running(mp.get_time())
    local buffering = runtime.snapshot.buffering
    local captions = runtime.ytdl.caption_loading_id ~= nil
    if performance then
      local reason = animation_running and "animation" or
        (tooltip_running and "tooltip") or (app_running and "app") or
        (subtitles_moving and "subtitles") or
        (buffering and "buffering") or (captions and "captions")
      if reason then
        local key = "continuous_" .. reason
        performance[key] = (performance[key] or 0) + 1
      end
    end
    return animation_running or tooltip_running or app_running or
      subtitles_moving or buffering or captions
  end,
  hidden_playback_progress_visible = function()
    return opts.show_mini_seekbar
  end
})
local function handle_snapshot(snapshot, now, full)
  if not full then return end
  playback_indicator:observe(snapshot, now)
  if #snapshot.chapters == 0 then runtime.chapter.open = false end
  if #snapshot.audio_items < 2 then runtime.audio.open = false end
  if snapshot.playlist_count == 0 then runtime.playlist.open = false end
end

local function present_layer(name, ass)
  local state = overlay_layers[name]
  local overlay = state.overlay
  if ass.text ~= "" then
    if not state.active or overlay.data ~= ass.text or
      state.presented_res_x ~= overlay.res_x or
      state.presented_res_y ~= overlay.res_y then
      overlay.data = ass.text
      overlay:update()
      if performance then
        performance.overlay_updates = performance.overlay_updates + 1
        performance.bytes = performance.bytes + #ass.text
      end
      state.presented_res_x, state.presented_res_y =
        overlay.res_x, overlay.res_y
    end
    state.active = true
  elseif state.active then
    overlay:remove()
    state.active = false
    state.presented_res_x, state.presented_res_y = nil, nil
  end
end

local function draw_overlay_layer(name, default_pass, register_interactions, into)
  local layer = overlay_layers[name]
  local overlay = layer.overlay
  overlay.res_x, overlay.res_y = runtime.viewport.w, runtime.viewport.h
  set_render_pass(name, default_pass, register_interactions)
  if name == "modal" and register_interactions then
    -- Modal pages reuse one overlay while their contents change. Disable the
    -- previous page's hitboxes first; controls drawn below re-enable only the
    -- hitboxes that belong to the current page.
    for _, hitbox in pairs(runtime.input.hitboxes) do
      if hitbox.render_pass == "modal" then hitbox.enabled = false end
    end
    runtime.input.keyboard_generation =
      runtime.input.keyboard_generation + 1
  end
  local ass = into or assdraw.ass_new()
  app:draw_layer(name, ass,
    Rect({x = 0, y = 0, w = runtime.viewport.w, h = runtime.viewport.h}))
  return ass
end

local renderer = frame_runtime.renderer.new({
  runtime = runtime,
  navigation = navigation,
  now = function() return mp.get_time() end,
  read_snapshot = read_player_snapshot,
  on_snapshot = handle_snapshot,
  update_animations = update_animation_targets,
  tooltip = tooltip_service,
  effects = effects,
  app = function() return app end,
  draw_layers = function(mode)
    ui_renderer:begin_frame()
    local full = mode == "full"
    -- the base layer still holds a merged frame (below): redraw every layer
    if overlay_layers.base.merged and not full then mode = "visual" end
    -- while the controls slide, the base, dynamic and hover layers go out as
    -- one overlay update: separate updates let mpv show a frame with one
    -- layer moved and another not, so parts drifted from their pills
    local merged = (full or mode == "visual") and
      runtime.controller.opacity:is_running() and assdraw.ass_new() or nil
    local drawn = {}
    if full or mode == "visual" then
      drawn.base = draw_overlay_layer("base", "base", full, merged)
    end
    drawn.dynamic = draw_overlay_layer("dynamic", "base", true, merged)
    if mode ~= "dynamic" then
      drawn.interaction = draw_overlay_layer("interaction", "base", false, merged)
      present_layer("modal", draw_overlay_layer("modal", "modal", true))
    end
    if merged then
      present_layer("base", merged)
      present_layer("dynamic", assdraw.ass_new())
      present_layer("interaction", assdraw.ass_new())
    else
      -- top layers first, so nothing leaving a merged base layer for its own
      -- layer is missing for a frame (the gear flickered)
      for _, name in ipairs({"interaction", "dynamic", "base"}) do
        if drawn[name] then present_layer(name, drawn[name]) end
      end
    end
    overlay_layers.base.merged = merged ~= nil
    local controller_bounds = runtime.controller.bounds
    -- the subtitles keep pace with the controls, sped up or not
    subtitle_position.offset_animation.stiffness = runtime.controller.opacity.stiffness
    subtitle_position.offset_animation.damping = runtime.controller.opacity.damping
    subtitle_position:update(
      controller_bounds and controller_bounds.h or 0,
      runtime.controller.opacity.target,
      runtime.viewport.h,
      mp.get_time(),
      -- while adjusting the height, show subtitles where they really are
      opts.adjust_subtitle_position and not (runtime.settings.open and
        runtime.settings.page == "subtitle_style"))
  end,
  on_frame = performance and function(mode)
    if mode == "full" then
      performance.full_frames = performance.full_frames + 1
    elseif mode == "visual" then
      performance.visual_frames = performance.visual_frames + 1
    elseif mode == "interaction" then
      performance.interaction_frames = performance.interaction_frames + 1
    else
      performance.dynamic_frames = performance.dynamic_frames + 1
    end
  end or nil,
  on_profile_phase = performance and function(name, elapsed)
    performance[name] = (performance[name] or 0) + elapsed
  end or nil,
  disable_dialog = function(binding) mp.disable_key_bindings(binding) end,
  update_mouse_area = function() runtime_host:update_mouse_area() end,
  schedule = function(delay, callback) return mp.add_timeout(delay, callback) end,
  on_rendered = function() runtime_host:update_frame_timer() end
})
render = function(refresh_snapshot, layer)
  if refresh_snapshot ~= false then snapshot_reader:invalidate() end
  -- while the controls slide, every redraw covers all layers, which then go
  -- out together (see draw_layers)
  if (layer == "interaction" or layer == "dynamic") and
    runtime.controller.opacity:is_running() then
    layer = "visual"
  end
  renderer:request_render(layer)
  runtime_host:update_frame_timer()
end

local function recreate_app() app = create_app(services) end
controller = controller_module.new({
  runtime = runtime, mp = mp, opts = opts, navigation = navigation,
  window_scale = function() return ui_renderer:window_scale() end,
  precise_seek = precise.seek,
  update_dragging = function() runtime_host:update_dragging() end,
  thumbnail = thumbnail_service, mouse_in = mouse_in,
  edge_seek_top_inset = edge_seek_top_inset,
  hitbox_at_cursor = hitbox_at_cursor,
  open_context_menu = open_context_menu,
  set_cursor_autohide = function(value)
    runtime_host:set_cursor_autohide(value)
  end,
  pointer_feedback_changed = function()
    return animation_coordinator:pointer_feedback_changed()
  end,
  tooltip_hover_changed = function()
    tooltip_service:reset_hover()
  end,
  window_controls_hover_changed = function(hovered)
    if app and app.window_controls then
      app.window_controls:set_interactive(
        hovered or (opts.show_on_mouse_move and runtime.controller.visible))
    end
  end,
  -- At 240 Hz, redrawing a pixel-sensitive seek preview on every hardware
  -- mouse sample costs more than the rest of the visible OSC. A 120 Hz cap
  -- still gives an 8.3 ms response while popup springs remain display-paced.
  pointer_interval = function()
    return math.max(runtime.timers.frame_interval, 1 / 120)
  end,
  render = function() render(false, "interaction") end,
  render_layout = function() render(false) end,
  render_dynamic = function() render(false, "dynamic") end,
  render_visibility = function() render(false) end,
  recreate_app = recreate_app
})

options_update_handler = function(changed)
  theme.refresh(opts)
  if changed.show_remaining_time then
    runtime.time.show_remaining = opts.show_remaining_time
  end
  if changed.adjust_time_with_speed then
    runtime.time.adjust_with_speed = opts.adjust_time_with_speed
  end
  if changed.show_remaining_time or changed.adjust_time_with_speed then
    runtime.frame.progress_second = nil
  end
  if changed.adjust_subtitle_position then
    subtitle_position:set_enabled(opts.adjust_subtitle_position)
  end
  if changed.show_empty_screen then
    app:update_video_presence(runtime.snapshot)
  end
  if changed.max_volume_percentage then
    max_volume_percentage = math.max(100, opts.max_volume_percentage > 0 and
      opts.max_volume_percentage or configured_volume_max)
    services.config.max_volume_percentage = max_volume_percentage
    mp.set_property_number("volume-max", max_volume_percentage)
  end
  if changed.context_menu then
    if not opts.context_menu then close_context_menu() end
    runtime_host:set_context_menu_enabled(opts.context_menu)
  end
  if changed.force_hwdec or changed.force_display_resample or
    changed.force_force_window or changed.force_geometry or
    changed.force_disable_auto_resize then
    apply_forced_mpv_options()
  end
  if changed.temporary_speed then temporary_speed:update_target() end
  if changed.sponsorblock_should_use or
    changed.sponsorblock_auto_skip_categories or
    changed.sponsorblock_ignore_categories or
    changed.sponsorblock_show_submit or
    changed.sponsorblock_show_voting or
    changed.skip_intro_outro_chapters or
    changed.skip_intro_detection_texts or
    changed.skip_outro_detection_texts then
    sponsorblock_service:on_options_changed(changed)
  end
  if changed.vidscale or changed.vidscale_reference or changed.vidscale_min then
    runtime.viewport.ui_scale = ui_renderer:window_scale()
  end
  if changed.dpi_scale or changed.single_click_actions_enabled or
    changed.seeking_zone_percentage or changed.seek_step_seconds or
    changed.max_volume_percentage or changed.ontop_button or
    changed.info_button or changed.prev_next_beside_play or changed.vidscale or
    changed.vidscale_reference or changed.vidscale_min or
    changed.accent_color then
    recreate_app()
  end
  if changed.show_on_mouse_move then
    if opts.show_on_mouse_move then controller:show()
    else controller:sync_visibility_with_pointer() end
  end
  if changed.mouse_timeout then
    if cursor_never_hides() then runtime_host:set_cursor_autohide("no") end
    if runtime.controller.visible then controller:show() end
  end
  render()
end

local config_path = mp.find_config_file("script-opts/material-osc.conf") or
  mp.command_native({"expand-path", "~~/script-opts/material-osc.conf"})
config_watcher = config_watcher_module.new({
  mp = mp,
  timers = timers,
  filesystem = filesystem,
  path = config_path,
  directory = select(1, filesystem:split(config_path)),
  options = opts,
  defaults = option_defaults,
  normalize = normalize_option_values,
  on_update = function(changed)
    normalize_option_values(opts)
    options_update_handler(changed)
  end,
  on_error = function(error)
    msg.warn("live material-osc configuration reload is unavailable: " ..
      tostring(error or ""))
  end
})
mp.register_event("shutdown", function() config_watcher:stop() end)
mp.register_event("shutdown", function() subtitle_position:dispose() end)
mp.register_event("shutdown", function() sponsorblock_service:dispose() end)
if performance then
  mp.register_event("shutdown", function()
    msg.warn(string.format(
      "profile full=%d visual=%d interaction=%d dynamic=%d " ..
        "overlay_updates=%d bytes=%d " ..
        "full(state=%.4f update=%.4f draw=%.4f) " ..
        "visual(state=%.4f update=%.4f draw=%.4f) " ..
        "interaction(state=%.4f update=%.4f draw=%.4f) " ..
        "dynamic(state=%.4f update=%.4f draw=%.4f)",
      performance.full_frames, performance.visual_frames,
      performance.interaction_frames,
      performance.dynamic_frames,
      performance.overlay_updates, performance.bytes,
      performance.full_state or 0, performance.full_update or 0,
      performance.full_draw or 0,
      performance.visual_state or 0, performance.visual_update or 0,
      performance.visual_draw or 0,
      performance.interaction_state or 0, performance.interaction_update or 0,
      performance.interaction_draw or 0,
      performance.dynamic_state or 0,
      performance.dynamic_update or 0, performance.dynamic_draw or 0))
    local property_counts = {}
    for name, count in pairs(performance) do
      local property_name = name:match("^property_(.+)$")
      if property_name then
        property_counts[#property_counts + 1] =
          property_name .. "=" .. tostring(count)
      end
    end
    table.sort(property_counts)
    msg.warn("profile properties " .. table.concat(property_counts, " "))
    local continuous_counts = {}
    for name, count in pairs(performance) do
      local reason = name:match("^continuous_(.+)$")
      if reason then
        continuous_counts[#continuous_counts + 1] =
          reason .. "=" .. tostring(count)
      end
    end
    table.sort(continuous_counts)
    msg.warn("profile continuous " .. table.concat(continuous_counts, " "))
  end)
end

runtime_host:start()
if cursor_never_hides() then runtime_host:set_cursor_autohide("no") end
if opts.show_on_mouse_move then controller:show() end
config_watcher:start()
updater:start()
