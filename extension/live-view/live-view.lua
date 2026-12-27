-- Live View: refresh the open sprite from a file drawn by the batch tools.
--
-- The server writes req-<id>.json into the queue folder; this extension
-- polls it every second (Timer), opens the referenced .aseprite file, and
-- composites the requested layer/frame onto the open sprite. All drawing
-- happens server-side with the batch tools (draw_rows, draw_line, ...);
-- the extension never draws. Set the queue folder to the host path of the
-- server's ASEPRITE_LIVE_QUEUE folder (see extension/README.md).
--
-- Live view only: edits are applied to the open sprite and are undoable in
-- the GUI; they are not saved unless the user saves.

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

local function find_layer(spr, name)
  for _, layer in ipairs(spr.layers) do
    if not layer.isGroup and layer.name == name then
      return layer
    end
  end
  return nil
end

local function do_refresh(req)
  local spr = app.sprite
  if not spr then error("no sprite open") end
  -- Strict identity: the open sprite must be saved as the requested file.
  -- No unsaved exemption -- an unsaved sprite has no verifiable identity,
  -- and a refresh must never paint into the wrong document.
  if not req.filename or req.filename == ""
      or basename(spr.filename or ""):lower() ~= basename(req.filename):lower() then
    error("open sprite is " .. tostring(spr.filename) .. ", expected " .. tostring(req.filename))
  end
  local frame_index = req.frame_index or 1
  if frame_index < 1 then error("frame_index out of range") end
  while #spr.frames < frame_index do spr:newFrame() end

  local tmp = app.open(req.file)
  if not tmp then error("could not open " .. req.file) end
  local ok, err = pcall(function()
    if frame_index > #tmp.frames then error("frame_index out of range in source") end
    local src_layer = find_layer(tmp, req.layer_name)
    if not src_layer then error("layer not found in source: " .. tostring(req.layer_name)) end
    local src_cel = src_layer:cel(tmp.frames[frame_index])
    if not src_cel then error("no cel at that layer/frame in source") end

    local layer = find_layer(spr, req.layer_name)
    if not layer then
      layer = spr:newLayer()
      layer.name = req.layer_name
    end
    local cel = nil
    for _, c in ipairs(spr.cels) do
      if c.layer == layer and c.frameNumber == frame_index then cel = c; break end
    end
    if not cel then cel = spr:newCel(layer, frame_index) end
    app.transaction("live-view refresh", function()
      local img = cel.image
      img:clear()
      img:drawImage(src_cel.image, src_cel.position.x, src_cel.position.y)
    end)
  end)
  tmp:close()
  if not ok then error(err) end
  app.refresh()
  return "refreshed " .. req.layer_name .. " frame " .. frame_index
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
  elseif req.op == "refresh" then
    local success, result = pcall(do_refresh, req)
    ok, message = success, success and result or tostring(result)
  else
    ok, message = false, "unknown op: " .. tostring(req.op)
  end
  write_file(app.fs.joinPath(dir, "res-" .. req.id .. ".json"),
    json.encode({ id = req.id, ok = ok, message = message }))
  os.remove(req_path)
end

-- Windows default: %APPDATA%\aseprite-mcp. The dialog can still
-- override this with any shared folder.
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
