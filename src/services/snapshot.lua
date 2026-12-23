local snapshot = {}

local channel_names = {[1] = "Mono", [2] = "Stereo", [6] = "5.1", [8] = "7.1"}
-- transfer curves of HDR video, from video-params/gamma
local hdr_transfer = {pq = true, hlg = true}

-- mpv's layout name when the container states one ("5.1(side)" -> "5.1"),
-- otherwise the usual layout for the channel count
function snapshot.channel_label(track)
  local layout = tostring(track["demux-channels"] or ""):gsub("%(.*%)$", "")
  if layout:match("^[%w%.]+$") and not layout:match("^unknown") then
    return (layout:gsub("^%l", string.upper))
  end
  local count = tonumber(track["demux-channel-count"]) or 0
  if count <= 0 then return nil end
  -- a speaker list without a standard name ("fl-fr-lfe-...") is shown as a count
  local unnamed = layout ~= "" and not layout:match("^unknown")
  return (not unnamed and channel_names[count]) or (count .. " ch")
end

function snapshot.adjust_time(seconds, speed, adjust_with_speed)
  local adjusted = math.max(0, tonumber(seconds) or 0)
  speed = tonumber(speed) or 1
  if adjust_with_speed and speed > 0 then adjusted = adjusted / speed end
  return adjusted
end

function snapshot.reader(deps)
  local runtime = deps.runtime
  local format_time = deps.format_time
  local friendly_quality_label = deps.friendly_quality_label
  assert(type(friendly_quality_label) == "function",
    "snapshot.reader requires friendly_quality_label")
  local max_volume_percentage = deps.max_volume_percentage
  local is_buffering = deps.is_buffering
  local properties = deps.properties

  local function property(name, default)
    if properties then
      local value = properties[name]
      return value == nil and default or value
    end
    return mp.get_property(name, default)
  end

  local function property_number(name, default)
    if properties then
      local value = tonumber(properties[name])
      return value == nil and default or value
    end
    return mp.get_property_number(name, default)
  end

  local function property_native(name, default)
    if properties then
      local value = properties[name]
      return value == nil and default or value
    end
    local value = mp.get_property_native(name)
    return value == nil and default or value
  end

  return function()
    local duration = property_number("duration", 0) or 0
    local position = property_number("time-pos", 0) or 0
    local speed = property_number("speed", 1) or 1
    local chapters = property_native("chapter-list", {}) or {}
    local chapter_index = property_number("chapter", -1) or -1
    local displayed_time
    if runtime.time.show_remaining and duration > 0 then
      displayed_time = "-" .. format_time(snapshot.adjust_time(
        duration - position, speed, runtime.time.adjust_with_speed))
    else
      displayed_time = format_time(snapshot.adjust_time(
        position, speed, runtime.time.adjust_with_speed))
    end
    local displayed_duration = snapshot.adjust_time(
      duration, speed, runtime.time.adjust_with_speed)

    local chapter_name = nil
    local chapter = chapters[chapter_index + 1]
    if chapter and type(chapter.title) == "string" and not chapter.title:match("^%s*$") then
      chapter_name = chapter.title
    end

    local playlist_native = property_native("playlist", {}) or {}
    local playlist_items = {}
    for index, entry in ipairs(playlist_native) do
      local title = entry.title
      if type(title) ~= "string" or title:match("^%s*$") then
        title = entry.filename or ("Item " .. tostring(index))
        title = title:gsub("[?#].*$", ""):gsub("[/\\]+$", "")
        title = title:match("([^/\\]+)$") or title
      end
      playlist_items[index] = {
        title = title,
        filename = entry.filename,
        current = entry.current == true,
        playing = entry.playing == true
      }
    end
    local playlist_pos = property_number("playlist-pos", -1) or -1
    local loop_playlist = property("loop-playlist", "no") or "no"
    local loop_file = property("loop-file", "no") or "no"
    local ab_loop_a = property_number("ab-loop-a")
    local ab_loop_b = property_number("ab-loop-b")
    local function loop_enabled(value)
      return value ~= "no" and value ~= "0"
    end
    local playlist_loop_mode = loop_enabled(loop_file) and "one" or
      (loop_enabled(loop_playlist) and "all" or "off")
    if not runtime.playlist.shuffle_initialized then
      runtime.playlist.shuffled = property_native("shuffle") == true
      runtime.playlist.shuffle_initialized = true
    end

    local video_id = property_number("vid", 0) or 0
    local video_items = {}
    local image_items = {}
    local video_stream_index = 0
    local subtitle_id = property_number("sid", 0) or 0
    local secondary_subtitle_id = property_number("secondary-sid", 0) or 0
    local subtitle_items = {{id = 0, label = "Off", language = nil}}
    local audio_id = property_number("aid", 0) or 0
    local audio_items = {{id = 0, label = "Off", language = nil}}
    local shader_items = {}
    local shaders = property_native("glsl-shaders", {}) or {}
    if type(shaders) == "table" then
      for _, path in ipairs(shaders) do
        path = tostring(path)
        shader_items[#shader_items + 1] = {
          id = path,
          label = path:match("([^/\\]+)$") or path,
          details = path,
          action_icon = "delete"
        }
      end
    end
    local function technical_details(track, kind)
      local details = {}
      local codec = track.codec
      if type(codec) == "string" and codec ~= "" then
        details[#details + 1] = codec
      end
      local bitrate = tonumber(track["demux-bitrate"]) or
        tonumber(track["hls-bitrate"])
      if kind == "video" then
        local width, height = tonumber(track["demux-w"]),
          tonumber(track["demux-h"])
        if width and width > 0 and height and height > 0 then
          details[#details + 1] = string.format("%dx%d", width, height)
        end
        local fps = tonumber(track["demux-fps"])
        if fps and fps > 0 then
          details[#details + 1] = string.format("%g fps", fps)
        end
        if bitrate and bitrate > 0 then
          details[#details + 1] = string.format("%d Kbps",
            math.floor(bitrate / 1000 + 0.5))
        end
      else
        local channels = snapshot.channel_label(track)
        if channels then details[#details + 1] = channels end
        if bitrate and bitrate > 0 then
          details[#details + 1] = string.format("%d Kbps",
            math.floor(bitrate / 1000 + 0.5))
        end
        local sample_rate = tonumber(track["demux-samplerate"])
        if sample_rate and sample_rate > 0 then
          details[#details + 1] = string.format("%g Hz", sample_rate)
        end
      end
      return table.concat(details, " · ")
    end
    for _, track in ipairs(property_native("track-list", {}) or {}) do
      if track.type == "video" then
        local label = track.title
        if type(label) ~= "string" or label:match("^%s*$") then
          local resolution = track["demux-w"] and track["demux-h"] and
            (tostring(track["demux-w"]) .. "×" .. tostring(track["demux-h"])) or nil
          label = resolution or ("Video " .. tostring(track.id))
        end
        local item = {
          id = tonumber(track.id) or track.id,
          label = label,
          language = track.lang,
          height = tonumber(track["demux-h"]),
          fps = tonumber(track["demux-fps"]),
          details = technical_details(track, "video")
        }
        if track.albumart == true or track.image == true then
          item.image = true
          item.video_index = video_stream_index
          item.details = item.details ~= "" and item.details or "Image"
          image_items[#image_items + 1] = item
        else
          video_items[#video_items + 1] = item
        end
        video_stream_index = video_stream_index + 1
      elseif track.type == "sub" then
        local label = track.title
        if type(label) ~= "string" or label:match("^%s*$") then
          label = track.lang and ("Subtitle " .. tostring(track.id)) or
            ("Subtitle " .. tostring(track.id))
        end
        subtitle_items[#subtitle_items + 1] = {
          id = tonumber(track.id) or track.id,
          label = label,
          language = track.lang
        }
        -- closed captions found in the video stream get selected after
        -- loading without a sid change, so follow the track's selection
        if track.selected then
          if track["main-selection"] == 1 then
            secondary_subtitle_id = tonumber(track.id) or secondary_subtitle_id
          else
            subtitle_id = tonumber(track.id) or subtitle_id
          end
        end
      elseif track.type == "audio" then
        local label = track.title
        if type(label) ~= "string" or label:match("^%s*$") then
          label = "Audio " .. tostring(track.id)
        end
        audio_items[#audio_items + 1] = {
          id = tonumber(track.id) or track.id,
          label = label,
          language = track.lang,
          details = technical_details(track, "audio")
        }
      end
    end

    if runtime.ytdl.active and #runtime.ytdl.items > 0 then
      local native_video_items = video_items
      video_items = runtime.ytdl.items
      -- a stream can offer one height at two frame rates (1080p 50 and 30
      -- fps): the playing track's details go to the row with its height and
      -- frame rate, else to the first row with its height
      local function same_fps(a, b)
        a, b = tonumber(a) or 0, tonumber(b) or 0
        return a <= 0 or b <= 0 or math.floor(a + 0.5) == math.floor(b + 0.5)
      end
      local function details_row(native_item)
        local by_height
        for _, item in ipairs(video_items) do
          if item.height == native_item.height then
            if same_fps(item.fps, native_item.fps) then return item end
            by_height = by_height or item
          end
        end
        return by_height
      end
      for _, item in ipairs(video_items) do
        for _, native_item in ipairs(native_video_items) do
          if item.height and native_item.height == item.height then
            if details_row(native_item) == item then
              item.details = native_item.details
              if (tonumber(item.fps) or 0) <= 0 then
                local fps = native_item.details and
                  native_item.details:match("([%d%.]+) fps$")
                item.fps = tonumber(fps) or item.fps
              end
            end
            item.label = friendly_quality_label(item.height, item.fps, item.width)
            break
          end
        end
      end
      local params = property_native("video-params", {}) or {}
      local current_height = tonumber(params.h)
      local current_fps = property_number("container-fps") or
        property_number("estimated-vf-fps")
      local rounded_fps = current_fps and math.floor(current_fps + 0.5) or 0
      if video_id > 0 then
        video_id = runtime.ytdl.selected_id
        if not video_id then
          for _, item in ipairs(video_items) do
            if item.height == current_height and
              (rounded_fps == 0 or (tonumber(item.fps) or 0) == 0 or
                item.fps == rounded_fps) then
              video_id = item.id
              break
            end
          end
        end
      end
    end

    local video_track_count = #video_items
    local selectable_video_items = {{id = 0, label = "Off", language = nil}}
    for _, item in ipairs(video_items) do
      selectable_video_items[#selectable_video_items + 1] = item
    end
    video_items = selectable_video_items
    if #image_items > 0 then
      video_items[#video_items + 1] = {separator = true, label = "Images"}
      for _, item in ipairs(image_items) do
        video_items[#video_items + 1] = item
      end
    end

    local audio_device_items = {}
    for _, device in ipairs(property_native("audio-device-list", {}) or {}) do
      if type(device) == "table" and device.name then
        audio_device_items[#audio_device_items + 1] = {
          id = device.name, label = device.description or device.name
        }
      end
    end

    return {
      duration = duration,
      position = position,
      paused = property_native("pause") == true,
      muted = property_native("mute") == true,
      fullscreen = property_native("fullscreen") == true,
      window_border = property_native("border") ~= false,
      title_bar = property_native("title-bar") ~= false,
      window_maximized = property_native("window-maximized") == true,
      ontop = property_native("ontop") == true,
      volume = property_number("volume", 0) or 0,
      speed = speed,
      sub_visibility = property_native("sub-visibility") ~= false,
      subtitle_text = property("sub-text", "") or "",
      secondary_sub_visibility =
        property_native("secondary-sub-visibility") ~= false,
      subtitle_delay = property_number("sub-delay", 0) or 0,
      subtitle_font_size = property_number("sub-font-size", 38) or 38,
      subtitle_border_size = property_number("sub-outline-size", 1.65) or 1.65,
      subtitle_color = property("sub-color", "#FFFFFFFF") or "#FFFFFFFF",
      subtitle_font = property("sub-font", "sans-serif") or "sans-serif",
      video_crop = property("video-crop", "") or "",
      video_aspect_override = property("video-aspect-override", "no") or "no",
      video_keepaspect = property_native("keepaspect") ~= false,
      video_panscan = property_number("panscan", 0) or 0,
      video_gamma = property_number("gamma", 0) or 0,
      video_brightness = property_number("brightness", 0) or 0,
      video_contrast = property_number("contrast", 0) or 0,
      video_saturation = property_number("saturation", 0) or 0,
      video_rotation = property_number("video-rotate", 0) or 0,
      shader_items = shader_items,
      video_is_hdr = hdr_transfer[(property_native("video-params", {}) or {}).gamma] == true,
      video_hdr_values = {
        ["tone-mapping"] = property("tone-mapping", "auto"),
        ["gamut-mapping-mode"] = property("gamut-mapping-mode", "auto"),
        ["hdr-compute-peak"] = property("hdr-compute-peak", "auto")
      },
      max_volume_percentage = math.max(100,
        property_number("volume-max", max_volume_percentage) or
          max_volume_percentage),
      chapter_index = chapter_index,
      chapters = chapters,
      subtitle_items = subtitle_items,
      subtitle_id = subtitle_id,
      secondary_subtitle_id = secondary_subtitle_id,
      audio_items = audio_items,
      audio_id = audio_id,
      audio_delay = property_number("audio-delay", 0) or 0,
      audio_device = property("audio-device", "auto") or "auto",
      audio_device_items = audio_device_items,
      audio_filters = property_native("af", {}) or {},
      chapter_name = chapter_name,
      time_text = displayed_time .. " / " .. format_time(displayed_duration),
      buffering = is_buffering(),
      network = property_native("demuxer-via-network") == true,
      cache_state = property_native("demuxer-cache-state", {}) or {},
      video_id = video_id,
      video_present = (property_number("vid", 0) or 0) > 0,
      video_items = video_items,
      video_track_count = video_track_count,
      playlist_items = playlist_items,
      playlist_pos = playlist_pos,
      playlist_count = #playlist_items,
      playlist_looping = playlist_loop_mode == "all",
      playlist_loop_mode = playlist_loop_mode,
      ab_loop_a = ab_loop_a,
      ab_loop_b = ab_loop_b,
      playlist_shuffled = runtime.playlist.shuffled == true,
      media_title = property("media-title", "") or ""
    }
  end
end

function snapshot.cached_reader(deps)
  local read_full = snapshot.reader(deps)
  local current = nil
  local invalidated = true
  local position = nil
  local duration = nil
  local cache_state = nil
  local subtitle_text = nil
  local revision = 0
  local service = {}

  local function refresh_time_text(value)
    local duration = value.duration or 0
    local playback_position = value.position or 0
    local displayed_time
    if deps.runtime.time.show_remaining and duration > 0 then
      displayed_time = "-" .. deps.format_time(snapshot.adjust_time(
        duration - playback_position, value.speed,
        deps.runtime.time.adjust_with_speed))
    else
      displayed_time = deps.format_time(snapshot.adjust_time(
        playback_position, value.speed, deps.runtime.time.adjust_with_speed))
    end
    local displayed_duration = snapshot.adjust_time(
      duration, value.speed, deps.runtime.time.adjust_with_speed)
    value.time_text = displayed_time .. " / " ..
      deps.format_time(displayed_duration)
  end

  function service:invalidate()
    invalidated = true
  end

  function service:update(name, value)
    if name == "time-pos" then
      position = tonumber(value) or 0
      if current then
        current.position = position
        refresh_time_text(current)
      end
    elseif name == "duration" then
      duration = tonumber(value) or 0
      if current then
        current.duration = duration
        refresh_time_text(current)
      end
    elseif name == "demuxer-cache-state" then
      cache_state = value or {}
      if current then current.cache_state = cache_state end
    elseif name == "sub-text" then
      subtitle_text = value or ""
      if current then current.subtitle_text = subtitle_text end
    end
  end

  function service:read()
    if invalidated or not current then
      current = read_full()
      invalidated = false
      revision = revision + 1
      current._revision = revision
    end
    if position ~= nil then current.position = position end
    if duration ~= nil then current.duration = duration end
    if cache_state ~= nil then current.cache_state = cache_state end
    if subtitle_text ~= nil then current.subtitle_text = subtitle_text end
    refresh_time_text(current)
    return current
  end

  return service
end

return snapshot
