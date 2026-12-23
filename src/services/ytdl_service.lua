local ytdl_service = {}

-- YouTube names a quality by the 16:9 tier it fills along its long side, so
-- 2560x1280 is 1440p and a 1080x1920 short is 1080p
local tiers = {144, 240, 360, 480, 720, 1080, 1440, 2160, 4320}
local function quality_tier(width, height)
  if width <= 0 then return height end
  local size = math.max(math.min(width, height), math.max(width, height) * 9 / 16)
  local nearest = tiers[1]
  for _, tier in ipairs(tiers) do
    if math.abs(tier - size) < math.abs(nearest - size) then nearest = tier end
  end
  return nearest
end

local function quality_label(height, fps, width)
  height, fps = tonumber(height) or 0, tonumber(fps) or 0
  if height > 0 then height = quality_tier(tonumber(width) or 0, height) end
  local label = height > 0 and (tostring(height) .. "p") or "Video"
  local badge = ({[1080] = "HD", [1440] = "2K", [2160] = "4K", [4320] = "8K"})[height]
  if badge then label = label .. " (" .. badge .. ")" end
  if fps > 30 then label = label .. " " .. tostring(math.floor(fps + 0.5)) .. "fps" end
  return label
end

ytdl_service.quality_label = quality_label

function ytdl_service.supports(url)
  if type(url) ~= "string" then return false end
  url = url:gsub("^ytdl://", "")
  local host = url:match("^https?://([^/%?#]+)")
  if not host then return false end
  host = host:lower():gsub(":%d+$", "")
  return host == "youtu.be" or host == "youtube.com" or
    host:match("%.youtube%.com$") ~= nil or
    host == "youtube-nocookie.com" or
    host:match("%.youtube%-nocookie%.com$") ~= nil
end

function ytdl_service.is_playlist_url(url)
  if not ytdl_service.supports(url) then return false end
  return url:match("[?&]list=[^&#]+") ~= nil
end

local function append_raw_options(command)
  local options = mp.get_property_native("ytdl-raw-options") or {}
  if type(options) ~= "table" then return end
  for key, value in pairs(options) do
    -- The quality probe always targets the current video. In particular,
    -- ignore material-osc's per-file yes-playlist option so the result still
    -- contains the video's formats rather than a playlist's entries.
    if key ~= "yes-playlist" and key ~= "no-playlist" then
      if value == true or value == "" then
        command[#command + 1] = "--" .. tostring(key)
      elseif value ~= false and value ~= nil then
        command[#command + 1] = "--" .. tostring(key)
        command[#command + 1] = tostring(value)
      end
    end
  end
end

function ytdl_service.new(args)
  local state = args.runtime.ytdl
  local process = args.process

  local function select_quality(item)
    if not item or not item.selector or not state.url then return end
    local position = mp.get_property_number("time-pos", 0) or 0
    local paused = mp.get_property_native("pause") == true
    local media_title = mp.get_property("media-title", "") or ""
    state.selected_id, state.pending_selected_id = item.id, item.id
    state.pending_playback_url = item.playback_url
    local subtitles = {}
    for _, track in ipairs(mp.get_property_native("track-list") or {}) do
      if track.type == "sub" and track.external and track["external-filename"] then
        subtitles[#subtitles + 1] = {
          url = track["external-filename"], title = track.title,
          language = track.lang, selected = track.selected == true
        }
      end
    end
    state.pending_subtitles = {
      tracks = subtitles,
      visible = mp.get_property_native("sub-visibility") ~= false
    }
    local load_options = {
      start = tostring(position), pause = paused and "yes" or "no",
      vid = "auto"
    }
    if not item.playback_url then
      load_options["ytdl-format"] = item.selector
    end
    if media_title ~= "" then load_options["force-media-title"] = media_title end
    args.runtime.loading.quality_switching = true
    args.runtime.loading.started_ms = mp.get_time() * 1000
    args.render()
    if args.before_quality_reload then args.before_quality_reload() end
    mp.command_native({name = "loadfile", url = item.playback_url or state.url,
      flags = "replace", options = load_options})
  end

  local function restore_subtitles()
    local pending = state.pending_subtitles
    if type(pending) ~= "table" then return end
    state.pending_subtitles = nil
    for _, subtitle in ipairs(pending.tracks or {}) do
      mp.commandv("sub-add", subtitle.url, subtitle.selected and "select" or "auto",
        subtitle.title or "Subtitle", subtitle.language or "und")
    end
    mp.set_property_native("sub-visibility", pending.visible ~= false)
  end

  local function attach_caption(item)
    if not item or not item.url or state.caption_loading_id then return end
    state.caption_request_id = state.caption_request_id + 1
    local request_id = state.caption_request_id
    state.caption_loading_id = item.id
    args.render()
    mp.command_native_async({"sub-add", item.url, "select",
      item.track_title or item.label, item.language}, function(success, result)
      if request_id ~= state.caption_request_id then return end
      state.caption_loading_id = nil
      if success and (not result or result.status == nil or result.status == 0) then
        args.set_settings_page("subtitles")
      else
        args.toast:error("Failed to load auto subtitle", {duration = 3})
      end
      args.render()
    end)
  end

  local function load_qualities()
    local path = mp.get_property("path", "") or ""
    if state.pending_playback_url and path == state.pending_playback_url then
      state.selected_id = state.pending_selected_id or state.selected_id
      state.pending_selected_id, state.pending_playback_url = nil, nil
      return
    end
    if not ytdl_service.supports(path) then
      state.active, state.source, state.url, state.is_live = false, nil, nil, nil
      state.items, state.caption_items, state.heatmap = {}, {}, nil
      state.selected_id, state.pending_selected_id = nil, nil
      state.pending_playback_url = nil
      return
    end
    if state.active and state.url == path and #state.items > 0 then
      state.selected_id = state.pending_selected_id or state.selected_id
      state.pending_selected_id = nil
      return
    end
    state.request_id = state.request_id + 1
    local request_id = state.request_id
    state.items, state.caption_items, state.selected_id, state.is_live = {}, {}, nil, nil
    state.heatmap = nil
    state.active, state.source, state.url = true, "youtube", path
    local function apply(data)
        if not data or type(data.formats) ~= "table" then return false end
        state.is_live = data.is_live == true or data.live_status == "is_live"
        local best = {}
        for _, format in ipairs(data.formats) do
          local height, width, fps = tonumber(format.height),
            tonumber(format.width), tonumber(format.fps)
          local id = tostring(format.format_id or "")
          if height and width and id ~= "" and format.vcodec and format.vcodec ~= "none" then
            local rounded_fps = fps and math.floor(fps + 0.5) or 0
            local key = tostring(height)
            local score = rounded_fps * 10000000 +
              (tonumber(format.tbr) or tonumber(format.vbr) or 0)
            if not best[key] or score > best[key].score then
              best[key] = {score = score, width = width, height = height,
                fps = rounded_fps, format_id = id,
                has_audio = format.acodec and format.acodec ~= "none",
                playback_url = format.protocol and
                  format.protocol:match("^m3u8") and
                  format.manifest_url == path and format.url or nil}
            end
          end
        end
        local items = {}
        for key, entry in pairs(best) do
          items[#items + 1] = {id = "ytdl:" .. key,
            label = quality_label(entry.height, entry.fps, entry.width),
            stream_quality = true, source = "youtube",
            selector = entry.has_audio and entry.format_id or
              (entry.format_id .. "+bestaudio/best"),
            playback_url = entry.playback_url,
            width = entry.width, height = entry.height, fps = entry.fps}
        end
        table.sort(items, function(a, b)
          if a.height ~= b.height then return a.height > b.height end
          return a.fps > b.fps
        end)
        state.items = items
        local captions = {}
        for language, formats in pairs(data.automatic_captions or {}) do
          local selected
          for _, caption in ipairs(formats) do
            if caption.ext == "vtt" then selected = caption break end
          end
          selected = selected or formats[1]
          if selected and selected.url then
            local name = selected.name or tostring(language)
            captions[#captions + 1] = {id = "auto:" .. tostring(language),
              label = name, track_title = name .. " (Auto)",
              language = tostring(language), url = selected.url}
          end
        end
        table.sort(captions, function(a, b) return a.label < b.label end)
        state.caption_items = captions
        -- YouTube's "Most replayed" data: {start_time, end_time, value 0..1}
        state.heatmap = type(data.heatmap) == "table" and data.heatmap or nil
        args.render()
        return true
    end

    -- mpv's ytdl_hook already ran yt-dlp for this URL; reuse its result
    local hook = mp.get_property_native("user-data/mpv/ytdl/json-subprocess-result")
    local cached = type(hook) == "table" and hook.status == 0 and
      args.utils.parse_json(hook.stdout or "")
    if type(cached) == "table" and
      (cached.original_url == path or cached.webpage_url == path) and
      apply(cached) then
      return
    end

    local command = {"yt-dlp", "--dump-single-json", "--no-playlist", "--no-warnings", path}
    append_raw_options(command)
    process:run_async(command, nil, function(success, result)
      if request_id ~= state.request_id or not success then return end
      apply(args.utils.parse_json(result.stdout or ""))
    end)
  end

  return {select_quality = select_quality, restore_subtitles = restore_subtitles,
    attach_caption = attach_caption, load_qualities = load_qualities}
end

return ytdl_service
