-- Live View: draws into the open sprite from JSON request files written by
-- the aseprite-mcp server. The server writes req-<id>.json into the queue
-- folder; this extension polls it every second (Timer), applies the request,
-- and writes res-<id>.json back. Set the queue folder to the host path of
-- the server's /work/.live folder (see extension/README.md).
--
-- Live view only: the batch tools remain the engine. Edits are undoable in
-- the GUI and are not saved unless the user saves.

local timer = nil

local function read_file(path)
  local fh = io.open(path, "r")
  if not fh then return nil end
  local data = fh:read("*a")
  fh:close()
  return data
end

local function write_file(path, data)
  local fh = io.open(path, "w")
  if not fh then return false end
  fh:write(data)
  fh:close()
  return true
end

local function basename(path)
  return (path:gsub("\\", "/"):match("([^/]+)$") or path)
end

-- A new sprite reports its title (e.g. "Untitled") as its filename, not a
-- path. Such sprites have no file identity to guard against, so draws go
-- into the active sprite without requiring a save first.
local function is_unsaved(spr)
  local f = spr.filename or ""
  return not f:find("%.aseprite$") and not f:find("[/\\]")
end

-- app.fs.listFiles, not io.popen: running a command triggers Aseprite's
-- security prompt (Execute access) on every poll until it is cached.
local function list_requests(dir)
  local ok, files = pcall(app.fs.listFiles, dir)
  if not ok or not files then return {} end
  local names = {}
  for _, name in ipairs(files) do
    if name:match("^req%-.+%.json$") then
      table.insert(names, name)
    end
  end
  table.sort(names)
  return names
end

local function hex_to_color(hex)
  hex = hex:gsub("^#", "")
  if #hex == 3 then
    return app.pixelColor.rgba(
      tonumber(hex:sub(1, 1) .. hex:sub(1, 1), 16),
      tonumber(hex:sub(2, 2) .. hex:sub(2, 2), 16),
      tonumber(hex:sub(3, 3) .. hex:sub(3, 3), 16), 255)
  elseif #hex == 6 or #hex == 8 then
    return app.pixelColor.rgba(
      tonumber(hex:sub(1, 2), 16),
      tonumber(hex:sub(3, 4), 16),
      tonumber(hex:sub(5, 6), 16),
      #hex == 8 and tonumber(hex:sub(7, 8), 16) or 255)
  end
  error("bad hex color: " .. hex)
end

local function find_layer(spr, name)
  for _, layer in ipairs(spr.layers) do
    if not layer.isGroup and layer.name == name then
      return layer
    end
  end
  return nil
end

local function do_draw_rows(req)
  local spr = app.sprite
  if not spr then error("no sprite open") end
  if req.filename and req.filename ~= "" and not is_unsaved(spr)
      and basename(spr.filename):lower() ~= basename(req.filename):lower() then
    error("open sprite is " .. spr.filename .. ", expected " .. req.filename)
  end
  local frame_index = req.frame_index or 1
  if frame_index < 1 then
    error("frame_index out of range")
  end
  while #spr.frames < frame_index do
    spr:newFrame() -- append at end; positional insert overshot by one
  end
  local layer = find_layer(spr, req.layer_name)
  if not layer then
    if req.create_if_missing then
      layer = spr:newLayer()
      layer.name = req.layer_name
    else
      error("layer not found: " .. tostring(req.layer_name))
    end
  end
  app.transaction("live-view draw_rows", function()
    local cel = nil
    for _, c in ipairs(spr.cels) do
      if c.layer == layer and c.frameNumber == frame_index then
        cel = c
        break
      end
    end
    if not cel then
      cel = spr:newCel(layer, frame_index)
    end
    local img = cel.image
    for row_idx, row in ipairs(req.rows) do
      for col_idx = 1, #row do
        local hex = req.legend[row:sub(col_idx, col_idx)]
        if hex then
          local px, py = (req.x or 0) + col_idx - 1, (req.y or 0) + row_idx - 1
          if px >= 0 and py >= 0 and px < img.width and py < img.height then
            img:putPixel(px, py, hex_to_color(hex))
          end
        end
      end
    end
  end)
  app.refresh() -- putPixel edits don't repaint the canvas on their own
  return "drawn " .. #req.rows .. " rows"
end

local function handle_request(req_path, dir)
  local raw = read_file(req_path)
  if not raw then return end
  local req = json.decode(raw)
  local ok, message
  if req.op == "ping" then
    ok, message = true, "live-view extension responding"
  elseif req.op == "sprite_info" then
    local spr = app.sprite
    if not spr then
      ok, message = false, "no sprite open"
    else
      local layers = {}
      for _, layer in ipairs(spr.layers) do
        layers[#layers + 1] = { name = layer.name, visible = layer.isVisible, opacity = layer.opacity }
      end
      ok = true
      message = json.encode({
        filename = spr.filename, width = spr.width, height = spr.height,
        frames = #spr.frames, cels = #spr.cels, layers = layers,
      })
    end
  elseif req.op == "resize_canvas" then
    local success, result = pcall(function()
      local spr = app.sprite
      if not spr then error("no sprite open") end
      if req.width < 1 or req.height < 1 then error("bad size") end
      app.transaction("live-view resize_canvas", function()
        spr:resize(req.width, req.height, 0, 0)
      end)
      app.refresh()
      return "resized to " .. req.width .. "x" .. req.height
    end)
    ok, message = success, success and result or tostring(result)
  elseif req.op == "delete_frame" then
    local success, result = pcall(function()
      local spr = app.sprite
      if not spr then error("no sprite open") end
      if req.frame_index < 1 or req.frame_index > #spr.frames then
        error("frame_index out of range")
      end
      app.transaction("live-view delete_frame", function()
        spr:deleteFrame(req.frame_index)
      end)
      app.refresh()
      return "deleted frame " .. req.frame_index
    end)
    ok, message = success, success and result or tostring(result)
  elseif req.op == "draw_rows" then
    local success, result = pcall(do_draw_rows, req)
    ok, message = success, success and result or tostring(result)
  elseif req.op == "clear_region" then
    local success, result = pcall(function()
      local spr = app.sprite
      if not spr then error("no sprite open") end
      local layer = find_layer(spr, req.layer_name)
      if not layer then error("layer not found: " .. tostring(req.layer_name)) end
      if req.frame_index < 1 or req.frame_index > #spr.frames then
        error("frame_index out of range")
      end
      app.transaction("live-view clear_region", function()
        local cel = nil
        for _, c in ipairs(spr.cels) do
          if c.layer == layer and c.frameNumber == req.frame_index then cel = c; break end
        end
        if not cel then cel = spr:newCel(layer, req.frame_index) end
        local img = cel.image
        local clear = app.pixelColor.rgba(0, 0, 0, 0)
        for py = req.y, req.y + req.height - 1 do
          for px = req.x, req.x + req.width - 1 do
            if px >= 0 and py >= 0 and px < img.width and py < img.height then
              img:putPixel(px, py, clear)
            end
          end
        end
      end)
      app.refresh()
      return "cleared " .. req.width .. "x" .. req.height
    end)
    ok, message = success, success and result or tostring(result)
  elseif req.op == "preview_png" then
    local success, result = pcall(function()
      local spr = app.sprite
      if not spr then error("no sprite open") end
      local img = Image(spr.width, spr.height, ColorMode.RGB)
      img:drawSprite(spr, req.frame_index or 1)
      -- req.output is a container path (/queue/…); write by basename
      -- into this host queue folder instead.
      local output = app.fs.joinPath(dir, basename(req.output))
      img:saveAs(output)
      return "preview saved: " .. output
    end)
    ok, message = success, success and result or tostring(result)
  else
    ok, message = false, "unknown op: " .. tostring(req.op)
  end
  write_file(app.fs.joinPath(dir, "res-" .. req.id .. ".json"),
    json.encode({ id = req.id, ok = ok, message = message }))
  os.remove(req_path)
end

-- Windows default: %APPDATA%\aseprite-mcp, which Docker bind-mounts as
-- /queue. The dialog can still override this with any shared folder.
local function default_queue_dir()
  local appdata = os.getenv("APPDATA")
  if appdata and appdata ~= "" then
    return appdata .. "\\aseprite-mcp"
  end
  return ""
end

local function poll(plugin)
  local dir = plugin.preferences.queue_dir
  if not dir or dir == "" then dir = default_queue_dir() end
  if dir == "" then return end
  for _, name in ipairs(list_requests(dir)) do
    pcall(handle_request, app.fs.joinPath(dir, name), dir)
  end
end

-- One harmless read/write/remove at startup, so Aseprite's file-access
-- prompts (Read/Write) happen once, in front of the user, instead of
-- stacking up behind every Timer tick. Grant them ("don't show again"
-- for full access) and polling stays silent.
local function warm_up(dir)
  if dir == "" then return end
  pcall(app.fs.makeAllDirectories, dir)
  local probe = app.fs.joinPath(dir, ".live-view-warmup")
  pcall(function()
    local fh = io.open(probe, "w")
    if fh then fh:write("ok"); fh:close() end
    io.open(probe, "r")
    os.remove(probe)
  end)
end

function init(plugin)
  plugin.preferences.queue_dir = plugin.preferences.queue_dir or ""
  warm_up(plugin.preferences.queue_dir ~= "" and plugin.preferences.queue_dir or default_queue_dir())
  timer = Timer{ interval = 1.0, ontick = function() poll(plugin) end }
  timer:start()
  pcall(function()
    plugin:newCommand{
      id = "LiveViewSetQueueDir",
      title = "Live View: Set Queue Folder...",
      -- "file_app" is the File-menu separator group before Exit; "edit"
      -- is not a group in gui.xml and the command would never appear.
      group = "file_app",
      onclick = function()
        local data = Dialog{ title = "Live View queue folder" }
          :entry{ id = "queue_dir", label = "Folder", text = plugin.preferences.queue_dir or "" }
          :button{ id = "ok", text = "OK" }
          :button{ id = "cancel", text = "Cancel" }
          :show().data
        if data.ok then
          plugin.preferences.queue_dir = data.queue_dir
        end
      end,
    }
  end)
  local resolved = plugin.preferences.queue_dir ~= "" and plugin.preferences.queue_dir or default_queue_dir()
  print("live-view: polling " .. (resolved ~= "" and resolved or "(no queue folder set)"))
end

function exit(plugin)
  if timer then timer:stop() end
end
