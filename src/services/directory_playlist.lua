local directory_playlist = {}

local MEDIA_EXTENSIONS = {
  -- Video
  ["3g2"] = true, ["3gp"] = true, ["asf"] = true, ["avi"] = true,
  ["flv"] = true, ["m2ts"] = true, ["m4v"] = true, ["mkv"] = true,
  ["mov"] = true, ["mp4"] = true, ["mpeg"] = true, ["mpg"] = true,
  ["mts"] = true, ["ogm"] = true, ["ogv"] = true, ["rm"] = true,
  ["rmvb"] = true, ["ts"] = true, ["vob"] = true, ["webm"] = true,
  ["wmv"] = true,
  -- Audio
  ["aac"] = true, ["ac3"] = true, ["aiff"] = true, ["alac"] = true,
  ["ape"] = true, ["dts"] = true, ["flac"] = true, ["m4a"] = true,
  ["mka"] = true, ["mp3"] = true, ["oga"] = true, ["ogg"] = true,
  ["opus"] = true, ["wav"] = true, ["wma"] = true,
}

local function extension(path)
  return tostring(path):match("%.([^./\\]+)$")
end

local function is_remote(path)
  return path == "-" or path:match("^%a[%w+.-]*://") ~= nil
end

-- names in mpv's own folder order: case ignored, numbers by value ("2"
-- before "10")
local function name_key(name)
  return (name:lower():gsub("%d+", function(digits)
    return ("0"):rep(20 - #digits) .. digits
  end))
end

function directory_playlist.new(args)
  local mp, opts = args.mp, args.opts
  local filesystem = args.filesystem
  local service = {}
  local is_windows = args.platform_runtime.is_windows

  local function same_name(left, right)
    if is_windows then return left:lower() == right:lower() end
    return left == right
  end

  function service:load()
    if opts.directory_playlist == false then return end

    -- An existing playlist was deliberately supplied, so do not replace or
    -- expand it. Adjacent files loaded by this service also take this path.
    local playlist = mp.get_property_native("playlist") or {}
    local source = mp.get_property("path", "") or ""
    -- mpv's autocreate-playlist (on in mpv.net) lists the folder by name, every
    -- entry recording the opened file as its playlist-path; for a date order,
    -- clear that list and build it below
    local from_folder = #playlist > 1
    for _, entry in ipairs(playlist) do
      from_folder = from_folder and entry["playlist-path"] == source
    end
    if from_folder and opts.directory_playlist_sort ~= "name" then
      mp.commandv("playlist-clear")
    elseif #playlist ~= 1 then
      return
    end

    if source == "" or is_remote(source) then return end

    local directory, current_name = filesystem:split(source)
    if not current_name or current_name == "" then return end
    if not directory or directory == "" then
      directory = mp.get_property("working-directory", ".") or "."
    end

    local filenames = filesystem:list(directory, "files")
    if not filenames then return end

    for _, name in ipairs(filenames) do
      local ext, path = extension(name), filesystem:join(directory, name)
      local info = ext and MEDIA_EXTENSIONS[ext:lower()] and
        not same_name(name, current_name) and filesystem:info(path)
      if info and info.is_file then mp.commandv("loadfile", path, "append") end
    end
    self:sort(opts.directory_playlist_sort)
  end

  -- puts the playlist in name or date ("newest", "oldest") order, undated
  -- entries last (also the playlist's Sort button); the playing one goes on
  function service:sort(mode)
    local items, positions = {}, {}
    for index, entry in ipairs(mp.get_property_native("playlist") or {}) do
      local info = filesystem:info(entry.filename)
      items[index] = {index = index, mtime = info and info.mtime, key = name_key(
        entry.title or entry.filename:match("[^/\\]+$") or entry.filename)}
      positions[index] = index
    end
    table.sort(items, function(left, right)
      if mode ~= "name" and left.mtime ~= right.mtime then
        if not (left.mtime and right.mtime) then return left.mtime ~= nil end
        return (left.mtime < right.mtime) == (mode == "oldest")
      end
      return left.key < right.key or left.key == right.key and left.index < right.index
    end)
    -- fill each position from the front with the entry it should hold
    for target, item in ipairs(items) do
      local from = target
      while positions[from] ~= item.index do from = from + 1 end
      if from ~= target then
        mp.commandv("playlist-move", from - 1, target - 1)
        table.insert(positions, target, table.remove(positions, from))
      end
    end
  end

  return service
end

return directory_playlist
