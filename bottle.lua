-- Shared by init.lua and recorder.lua: the notes on disk and when they are due.
local M = {}

local FIELDS =
  { "moment", "target", "block", "session", "armed", "snooze", "color", "from", "text" }

function M.data_dir()
  local base = os.getenv("XDG_DATA_HOME") or (os.getenv("HOME") .. "/.local/share")
  return base .. "/rex-bottle"
end

-- Removes control codes, so a note cannot drive the terminal that shows it.
function M.clean(text)
  text = text:gsub("%c", "")
  -- Removing one C1 code can join the bytes around it into another.
  local found
  repeat
    text, found = text:gsub("\194[\128-\159]", "")
  until found == 0
  return text
end

-- A reported directory is a file:// URL or a plain path.
function M.path(pwd)
  local url = pwd:match("^file://[^/]*(/.*)$")
  if url then pwd = url:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end) end
  if pwd ~= "/" then pwd = pwd:gsub("/+$", "") end
  return pwd
end

function M.under(dir, folder)
  if folder == "/" then return true end
  return dir == folder or dir:sub(1, #folder + 1) == folder .. "/"
end

local function device(name, color)
  return {
    color = color,
    header = function() return name .. " connected" end,
    when = function() return "when I connect from my " .. name end,
    fires = function(note, ev) return ev.kind == "device" and ev.platform == note.target end,
  }
end

-- What differs between moments, by the names the config file uses.
local MOMENTS = {
  agent = {
    color = "cyan",
    header = function() return "agent finished" end,
    when = function() return "when the agent finishes" end,
    fires = function(note, ev) return ev.kind == "finished" and ev.block == note.target end,
  },
  folder = {
    color = "yellow",
    header = function(target) return "back in " .. target end,
    when = function(target) return "back in " .. target end,
    -- Due on entering the folder from outside it.
    fires = function(note, ev)
      return ev.kind == "pwd"
        and M.under(ev.dir, note.target)
        and not (ev.was and M.under(ev.was, note.target))
    end,
  },
  port = {
    color = "green",
    header = function(target) return "port " .. target .. " opened" end,
    when = function(target) return "when port " .. target .. " opens" end,
    fires = function(note, ev) return ev.kind == "port" and tostring(ev.port) == note.target end,
  },
  exit = {
    color = "magenta",
    header = function() return "program ended" end,
    when = function() return "when the program exits" end,
    fires = function(note, ev) return ev.kind == "exit" and tostring(ev.pid) == note.target end,
  },
  mac = device("Mac", "blue"),
  iphone = device("iPhone", "blue"),
}

-- The name of a note's moment in MOMENTS.
function M.key(note)
  if note.moment ~= "device" then return note.moment end
  return note.target == "ios" and "iphone" or "mac"
end

function M.encode(note)
  local lines = {}
  for _, k in ipairs(FIELDS) do
    if note[k] ~= nil then lines[#lines + 1] = k .. "=" .. tostring(note[k]) end
  end
  return table.concat(lines, "\n") .. "\n"
end

function M.decode(s)
  local note = {}
  for k, v in s:gmatch("(%a+)=([^\n]*)") do
    note[k] = v
  end
  if not (note.moment and note.target and note.text and MOMENTS[M.key(note)]) then return nil end
  note.armed = note.armed == "true"
  note.snooze = tonumber(note.snooze) or 0
  return note
end

-- True when the program has just finished.
function M.finished(before, state)
  if state == "done" then return before ~= "done" end
  return state == "idle" and before == "working"
end

-- Applies one event to a note. Returns due, changed.
--   { kind = "finished", block }        a program finished in a pane
--   { kind = "pwd", block, dir, was }   a pane reported its folder
--   { kind = "gone", block }            a pane was closed
--   { kind = "port", port }             a port opened
--   { kind = "exit", pid }              a process ended
--   { kind = "device", platform }       an app connected
function M.step(note, ev)
  if note.snooze > 0 then return false, false end
  -- A folder note waits until its pane has left, else it would open at once.
  if note.moment == "folder" and not note.armed then
    local left = ev.block == note.block
      and (ev.kind == "gone" or (ev.kind == "pwd" and not M.under(ev.dir, note.target)))
    if left then note.armed = true end
    return false, left
  end
  if note.moment == "exit" and not note.armed then return false, false end
  return MOMENTS[M.key(note)].fires(note, ev), false
end

local function port_number(v)
  local n = tonumber(v)
  if n and n % 1 == 0 and n >= 1 and n <= 65535 then return string.format("%d", n) end
end

-- "5432 Load the data" -> "5432", "Load the data". One prompt carries both.
function M.port_note(input)
  local digits, text = input:match("^%s*(%d+)%s+(.+)$")
  local port = port_number(digits)
  if port then return port, text end
end

local SHELLS = {
  sh = true,
  bash = true,
  zsh = true,
  fish = true,
  dash = true,
  ksh = true,
  tcsh = true,
  nu = true,
  login = true,
}

-- The program a pane is running, from the terminal's process method.
function M.program(process)
  local f = process and process.foreground
  if not (f and f.pid and f.name) or SHELLS[f.name] then return nil end
  return tostring(f.pid), f.name
end

function M.block_call(session_id, block_id, method)
  return rex.call("block.method", { session_id = session_id, block_id = block_id, method = method })
end

local function call_block(ctx, method) return M.block_call(ctx.session_id, ctx.block_id, method) end

-- What each moment waits for. Each returns moment, target.
M.TARGETS = {
  agent = function(ctx) return "agent", ctx.block_id end,
  folder = function(ctx)
    local r, err = call_block(ctx, "pwd")
    if not (r and r.pwd) then
      error("This pane has not reported its folder: " .. tostring(err or "no directory"), 0)
    end
    local dir = M.path(r.pwd)
    -- A line break in a folder name would add fields to the note file.
    if M.clean(dir) ~= dir then error("This folder name has control characters.", 0) end
    return "folder", dir
  end,
  port = function(_, preset) return "port", preset.target end,
  exit = function(ctx)
    local pid, name = M.program(call_block(ctx, "process"))
    -- "rex" is the note command itself, typed in a shell. It ends at once.
    if not pid or name == "rex" then error("No program is running in this pane.", 0) end
    return "exit", pid
  end,
  mac = function() return "device", "macos" end,
  iphone = function() return "device", "ios" end,
}

-- The longest text that leaves the keys visible in the note pane.
M.MAX_TEXT = 200

-- Characters in UTF-8 text. A byte outside a whole character counts as one too,
-- so invalid bytes cannot slip past a length limit.
function M.length(s)
  s = s:gsub("[\240-\244][\128-\191][\128-\191][\128-\191]", "x")
    :gsub("[\224-\239][\128-\191][\128-\191]", "x")
    :gsub("[\194-\223][\128-\191]", "x")
  return #s
end

-- A longer text pushes the keys out of the small note pane.
local function too_long(text)
  if M.length(text) > M.MAX_TEXT then
    return "text is longer than " .. M.MAX_TEXT .. " characters"
  end
end

-- One line of text from a command argument, which can be a number or a boolean.
local function argument(v)
  if v == nil then return nil end
  v = M.clean((tostring(v):gsub("%s+", " "))):match("^ *(.-) *$")
  if v ~= "" then return v end
end

-- Checks the arguments of note.lua. Returns the request, or nil and the reason.
function M.request(args)
  local key, text, from = argument(args.when), argument(args.text), argument(args.from)
  if not MOMENTS[key or ""] then
    return nil, "when must be agent, folder, port, exit, mac or iphone"
  end
  if not text then return nil, "text is missing" end
  if too_long(text) then return nil, too_long(text) end
  from = from or "an agent"
  if M.length(from) > 40 then return nil, "from is longer than 40 characters" end
  local port
  if key == "port" then
    port = port_number(args.port)
    if not port then return nil, "port must be a number from 1 to 65535" end
  end
  return { key = key, text = text, from = from, target = port }
end

function M.describe(note)
  local when = MOMENTS[M.key(note)].when(M.clean(note.target))
  -- A time that has passed marks a note that is due, not one that waits.
  if note.snooze > os.time() then when = when .. " (snoozed)" end
  if note.from then when = when .. ", from " .. M.clean(note.from) end
  return when
end

local SGR = { red = "31", green = "32", yellow = "33", blue = "34", magenta = "35", cyan = "36" }

-- The terminal color code of a note: its own color, else the one of its moment.
function M.color(note, cfg)
  return SGR[note.color or ""] or SGR[cfg.colors[M.key(note)] or ""] or "0"
end

function M.header(note)
  local header = M.clean(MOMENTS[M.key(note)].header(note.target))
  if note.from then header = header .. " - from " .. M.clean(note.from) end
  return header
end

function M.config_path()
  local base = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
  return base .. "/rex/rex-bottle.lua"
end

local function line(v)
  if type(v) ~= "string" then return nil end
  v = M.clean(v)
  if v:match("%S") then return v end
end

local function preset(p)
  if type(p) ~= "table" then return nil, "not a table" end
  local out = { title = line(p.title), moment = p.moment, color = p.color }
  if not out.title then return nil, "title is missing" end
  if not MOMENTS[p.moment or ""] then return nil, "unknown moment" end
  if p.color ~= nil and not SGR[p.color] then return nil, "unknown color" end
  if p.moment == "port" then
    out.target = port_number(p.target)
    if not out.target then return nil, "a port preset needs a target from 1 to 65535" end
  end
  if p.text ~= nil then
    out.text = line(p.text)
    if not out.text then return nil, "text is empty" end
    if too_long(out.text) then return nil, too_long(out.text) end
  end
  return out
end

-- The options given to setup(). The recorder is another process, so they go
-- through a file.
function M.options_path() return M.data_dir() .. "/options.json" end

function M.save_options(options)
  if type(options) ~= "table" or next(options) == nil then
    os.remove(M.options_path())
    return
  end
  M.prepare()
  M.write(M.options_path(), rex.json.encode(options))
end

local function saved_options()
  local s = M.read(M.options_path())
  if not s then return nil end
  local ok, options = pcall(function() return rex.json.decode(s) end)
  return ok and type(options) == "table" and options or nil
end

local function merge(user, options)
  for k, v in pairs(options) do
    if (k == "colors" or k == "titles") and type(v) == "table" and type(user[k]) == "table" then
      for name, value in pairs(v) do
        user[k][name] = value
      end
    else
      user[k] = v
    end
  end
end

-- Reads the optional config file, then the setup() options, which win. Never
-- raises: a bad entry is skipped and reported in the second result.
function M.config(path, options)
  local cfg = { autostart = true, snooze_minutes = 10, colors = {}, titles = {}, presets = {} }
  for k, v in pairs(MOMENTS) do
    cfg.colors[k] = v.color
  end
  if not path then
    path, options = M.config_path(), options or saved_options()
  end

  local errors, user = {}, {}
  local function bad(what) errors[#errors + 1] = what end
  local f = io.open(path, "r")
  if f then
    f:close()
    local chunk, err = loadfile(path)
    local ok, result
    if chunk then
      ok, result = pcall(chunk)
      err = not ok and result
    end
    if ok and type(result) == "table" then
      user = result
    else
      bad(tostring(err or "the config file must return a table"))
    end
  end
  merge(user, options or {})

  local function section(name)
    local v = user[name]
    if v == nil then return {} end
    if type(v) == "table" then return v end
    bad(name .. " must be a table")
    return {}
  end
  if type(user.autostart) == "boolean" then
    cfg.autostart = user.autostart
  elseif user.autostart ~= nil then
    bad("autostart must be true or false")
  end
  local m = user.snooze_minutes
  if type(m) == "number" and m > 0 then
    cfg.snooze_minutes = m
  elseif m ~= nil then
    bad("snooze_minutes must be a number above 0")
  end
  for k, v in pairs(section("colors")) do
    if MOMENTS[k] and SGR[v] then
      cfg.colors[k] = v
    else
      bad("colors." .. tostring(k))
    end
  end
  for k, v in pairs(section("titles")) do
    if MOMENTS[k] and line(v) then
      cfg.titles[k] = line(v)
    else
      bad("titles." .. tostring(k))
    end
  end
  for i, p in ipairs(section("presets")) do
    local good, why = preset(p)
    if good then
      cfg.presets[#cfg.presets + 1] = good
    else
      bad("preset " .. i .. ": " .. why)
    end
  end
  if #errors > 0 then return cfg, table.concat(errors, "; ") end
  return cfg
end

function M.read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

-- Writes through a temporary file, so a reader never sees half a note.
function M.write(path, s)
  local f = assert(io.open(path .. ".tmp", "w"))
  assert(f:write(s))
  assert(f:close())
  assert(os.rename(path .. ".tmp", path))
end

-- Creates the data folder, private to the user.
function M.prepare()
  local dir = M.data_dir()
  local r, err = rex.exec { "mkdir", "-p", dir .. "/notes" }
  assert(r and r.ok, "rex-bottle: cannot create the notes folder: " .. tostring(err))
  -- mkdir -m would skip the parent and folders that already exist.
  r, err = rex.exec { "chmod", "700", dir, dir .. "/notes" }
  assert(r and r.ok, "rex-bottle: cannot protect the notes folder: " .. tostring(err))
end

function M.note_path(id) return M.data_dir() .. "/notes/" .. id end

function M.save(id, note) M.write(M.note_path(id), M.encode(note)) end

-- ctx: block_id and session_id of the pane that the note belongs to.
function M.add(ctx, moment, target, text, color, from)
  text = M.clean(text)
  if text == "" then return end
  if too_long(text) then error("Note not saved: " .. too_long(text) .. ".", 0) end
  M.prepare()
  M.save(M.new_id(), {
    moment = moment,
    target = target,
    block = ctx.block_id,
    session = ctx.session_id,
    armed = moment == "exit",
    snooze = 0,
    color = color,
    from = from,
    text = text,
  })
end

function M.load(id)
  local s = M.read(M.note_path(id))
  return s and M.decode(s)
end

-- The note on screen, kept on disk so that a restarted recorder reads its answer.
local function shown_path() return M.data_dir() .. "/shown" end

function M.save_shown(shown)
  if not shown then
    os.remove(shown_path())
    return
  end
  M.write(shown_path(), rex.json.encode(shown))
end

function M.load_shown()
  local s = M.read(shown_path())
  if not s then return nil end
  local ok, shown = pcall(function() return rex.json.decode(s) end)
  return ok and type(shown) == "table" and shown.id and shown.result and shown or nil
end

function M.ids()
  local r = rex.exec { "ls", "-1", M.data_dir() .. "/notes" }
  local ids = {}
  for name in ((r and r.stdout) or ""):gmatch("[^\n]+") do
    if not name:match("%.tmp$") then ids[#ids + 1] = name end
  end
  return ids
end

function M.new_id()
  local tmp = os.tmpname()
  os.remove(tmp)
  return os.time() .. "-" .. tmp:match("[^/]+$"):gsub("%W", "")
end

function M.recorder_running()
  local beat = tonumber(M.read(M.data_dir() .. "/heartbeat") or "")
  return beat ~= nil and os.time() - beat <= 5
end

-- The installed version, from the .version file next to the code.
function M.version(dir)
  local v = M.clean(M.read(dir .. ".version") or ""):match("^%s*(.-)%s*$")
  return v ~= "" and v or "unknown"
end

-- The version the running recorder started with.
function M.recorder_version_path() return M.data_dir() .. "/version" end

function M.status(running, installed, recorded)
  if not running then return "v" .. installed .. ", recorder is NOT running" end
  if recorded ~= installed then
    return "v" .. installed .. ", recorder is old: run Bottle: stop the recorder"
  end
  return "v" .. installed .. ", recorder running"
end

-- The recorder runs while the owner file holds its token.
function M.owner_path() return M.data_dir() .. "/owner" end

function M.stop()
  M.prepare()
  M.write(M.owner_path(), "stop")
  os.remove(M.data_dir() .. "/heartbeat")
end

-- Runs recorder.lua in the background after a delay in seconds. It exits at once
-- if a recorder already runs.
function M.spawn(dir, delay)
  M.prepare()
  local script = 'PATH="$PATH:$HOME/Library/Application Support/com.superlogical.rex/'
    .. 'RexServer/Versions/Current/Rex Server.app/Contents/MacOS:/usr/local/bin:/opt/homebrew/bin"\n'
    .. 'sleep "$3"; exec rex do "$1" --all >>"$2" 2>&1'
  return rex.exec.start({
    "/bin/sh",
    "-c",
    script,
    "sh",
    dir .. "recorder.lua",
    M.data_dir() .. "/recorder.log",
    tostring(delay),
  }, { detach = true })
end

-- Starts the recorder if it is not running, and waits for it.
function M.start(dir)
  if M.recorder_running() then return true end
  if not M.spawn(dir, 0) then return false end
  for _ = 1, 3 do
    rex.exec { "sleep", "1" }
    if M.recorder_running() then return true end
  end
  return false
end

return M
