-- lua5.1 tests/recorder.lua   (or: rex do tests/recorder.lua)
-- Runs recorder.lua and init.lua against a fake Rex and files held in memory:
-- no pane opens and no real note is read or written.
local here = debug.getinfo(1, "S").source:match("^@?(.*/)") or "./"
local root = here .. "../"
local real_open, real_print = io.open, print

local function eq(got, want, what)
  if got ~= want then error(what .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local files, temps = {}, 0
io.open = function(path, mode)
  -- Only the plugin's own files come from disk, never the user's config.
  if path:sub(1, #root) == root then return real_open(path, mode) end
  if mode == "r" then
    local s = files[path]
    if not s then return nil end
    return { read = function() return s end, close = function() return true end }
  end
  local buffer = ""
  return {
    write = function(_, s)
      buffer = buffer .. s
      return true
    end,
    close = function()
      files[path] = buffer
      return true
    end,
  }
end
os.remove = function(path)
  files[path] = nil
  return true
end
os.rename = function(from, to)
  files[to], files[from] = files[from], nil
  return true
end
os.tmpname = function()
  temps = temps + 1
  return "/tmp/fake" .. temps
end
print = function() end -- the recorder's log

local ctx = { block_id = "p1", session_id = "s" }

-- A fresh Rex with one pane, p1, and no notes.
local function world()
  files = {}
  local w = { panes = { p1 = true }, opened = 0, actions = {}, handlers = {}, pwd = "/a" }
  local blobs = {}

  local function exec(_, argv)
    if argv[1] == "ls" then
      local ids = {}
      for path in pairs(files) do
        local id = path:match("/notes/(.+)$")
        -- Not every Lua ignores an appended nil.
        if id then ids[#ids + 1] = id end
      end
      table.sort(ids)
      return { ok = true, stdout = table.concat(ids, "\n") }
    end
    if argv[1] ~= "rex" then return { ok = true, stdout = "" } end
    if w.fail_open == "raise" then error("boom") end
    if w.fail_open then return { ok = false, stdout = "", stderr = "no" } end
    w.opened = w.opened + 1
    w.note_pane = "block:" .. w.opened
    w.panes[w.note_pane] = true
    return { ok = true, stdout = w.note_pane }
  end

  local function call(method)
    if method == "session.list" then return { sessions = { { session_id = "s" } } } end
    if method == "client.list" then return { clients = {} } end
    if method == "block.method" then return { pwd = w.pwd } end
    local blocks = {}
    for id in pairs(w.panes) do
      blocks[#blocks + 1] = { block_id = id }
    end
    return { active_window_id = "w", windows = { { layers = { { blocks = blocks } } } } }
  end

  rex = {
    json = {
      encode = function(v)
        blobs[#blobs + 1] = v
        return "#" .. #blobs
      end,
      decode = function(s) return blobs[tonumber(s:sub(2))] end,
    },
    exec = setmetatable({ start = function() return nil, "no shell" end }, { __call = exec }),
    call = call,
    session = { describe_block = function() return { block = { window_id = "w" } } end },
    on = function(event, fn) w.handlers[event] = fn end,
    after = function() end,
    every = function(_, fn) w.tick = fn end,
    stop = function() end,
    action = function(a) w.actions[a.name] = a.run end,
    ui = {
      input = function(o)
        w.prompt, w.prefill = o, o.value
        return w.typed
      end,
      pick = function(o) w.title = o.title end,
    },
  }

  w.bottle = dofile(root .. "bottle.lua")
  w.data = w.bottle.data_dir()

  function w.note() return w.bottle.load(w.bottle.ids()[1]) end
  function w.add(text) w.bottle.add(ctx, "agent", "p1", text or "hello") end

  -- Starting again stands for a restart: the old heartbeat has expired.
  function w.start()
    files[w.data .. "/heartbeat"] = nil
    dofile(root .. "recorder.lua")
  end

  function w.finish()
    for _, state in ipairs { "working", "done" } do
      w.handlers["terminal.program_status_changed"](ctx, { record = { state = state } })
    end
  end

  -- What the note pane does when a key is pressed.
  function w.press(key)
    files[w.data .. "/result-" .. w.bottle.load_shown().id] = key
    w.tick()
  end

  return w
end

local cases = {}
local function case(name, run) cases[#cases + 1] = { name = name, run = run } end

case("done deletes the note", function()
  local w = world()
  w.add()
  w.start()
  w.finish()
  eq(w.opened, 1, "opened")
  w.press("d")
  eq(#w.bottle.ids(), 0, "notes left")
  eq(w.bottle.load_shown(), nil, "shown")
end)

case("snooze brings the note back", function()
  local w = world()
  w.add()
  w.start()
  w.finish()
  w.press("s")
  eq(w.note().snooze > os.time(), true, "waits")
  eq(w.opened, 1, "not yet")
  local note = w.note()
  note.snooze = 1
  w.bottle.save(w.bottle.ids()[1], note)
  w.tick()
  eq(w.opened, 2, "back")
end)

case("keep waits for the next time", function()
  local w = world()
  w.add()
  w.start()
  w.finish()
  w.press("k")
  eq(w.note().snooze, 0, "not snoozed")
  w.tick()
  eq(w.opened, 1, "quiet")
  w.finish()
  eq(w.opened, 2, "next time")
end)

case("closing the note pane keeps the note", function()
  local w = world()
  w.add()
  w.start()
  w.finish()
  w.panes[w.note_pane] = nil
  w.tick()
  eq(w.bottle.load_shown(), nil, "shown")
  eq(w.note().snooze, 0, "kept")
end)

for _, mode in ipairs { "exit status", "raise" } do
  case("a failed open is retried: " .. mode, function()
    local w = world()
    w.add()
    w.start()
    w.fail_open = mode
    w.finish()
    eq(w.note().snooze > os.time(), true, "waits")
    w.fail_open = nil
    local note = w.note()
    note.snooze = 1
    w.bottle.save(w.bottle.ids()[1], note)
    w.tick()
    eq(w.opened, 1, "opened")
  end)
end

case("a restart keeps the note on screen and the queue", function()
  local w = world()
  w.add("one")
  w.add("two")
  w.start()
  w.finish()
  w.start()
  w.tick()
  eq(w.opened, 1, "no second pane")
  w.press("d")
  eq(w.opened, 2, "the queued note opens")
  w.press("d")
  eq(#w.bottle.ids(), 0, "notes left")
end)

case("a folder name with a line break is refused", function()
  local w = world()
  w.pwd = "/a\nmoment=port"
  eq(pcall(w.bottle.TARGETS.folder, ctx), false, "refused")
end)

case("a refused long note is offered again", function()
  local w = world()
  dofile(root .. "init.lua")
  w.typed = string.rep("a", 201)
  eq(pcall(w.actions.bottle_agent, ctx), false, "refused")
  pcall(w.actions.bottle_agent, ctx)
  eq(w.prefill, w.typed, "prefilled")
  eq(w.prompt.title:find("Your note (201 of 200)", 1, true), 1, "count")
  eq(w.prompt.placeholder, "Up to 200 characters", "hint")
  w.typed = "short"
  w.actions.bottle_agent(ctx)
  pcall(w.actions.bottle_agent, ctx)
  eq(w.prefill, nil, "forgotten once saved")

  -- The port is not part of the count.
  w.typed = "5432 " .. string.rep("a", 201)
  pcall(w.actions.bottle_port, ctx)
  pcall(w.actions.bottle_port, ctx)
  eq(w.prefill, w.typed, "port note prefilled")
  eq(w.prompt.title:find("(201 of 200)", 1, true) ~= nil, true, "port note count")
end)

case("a recorder that cannot start is reported", function()
  local w = world()
  dofile(root .. "init.lua")
  w.actions.bottle_waiting(ctx)
  eq(w.title:find("Cannot start the recorder: no shell", 1, true) ~= nil, true, "reported")
  files[w.data .. "/heartbeat"] = tostring(os.time())
  w.actions.bottle_waiting(ctx)
  eq(w.title:find("Cannot start", 1, true), nil, "hidden while running")
end)

for _, c in ipairs(cases) do
  local ok, err = pcall(c.run)
  if not ok then error(c.name .. ": " .. tostring(err), 0) end
end

real_print(#cases .. " recorder tests passed")
