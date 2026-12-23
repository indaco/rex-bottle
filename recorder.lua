-- Message in a Bottle: waits for each note's moment and opens it.
--   rex do /path/to/rex-bottle/recorder.lua --all
local here = debug.getinfo(1, "S").source:match("^@?(.*/)") or "./"
local bottle = dofile(here .. "bottle.lua")

local NOTE = [[
printf '\033[%sm  ⚓ %s\033[0m\n  %s\n\n  Click here, then:  d Done   s Snooze   k Keep\n' "$1" "$2" "$3"
old=$(stty -g)
stty -icanon -echo min 1 time 0
while k=$(dd bs=1 count=1 2>/dev/null); do
  case $k in d|s|k) break ;; esac
done
stty "$old"
printf '%s' "$k" > "$4"
]]

bottle.prepare()
if bottle.recorder_running() then
  print("Message in a Bottle: a recorder is already running.")
  return
end

local heartbeat = bottle.data_dir() .. "/heartbeat"
local token = bottle.new_id()
bottle.write(bottle.owner_path(), token)
bottle.write(bottle.recorder_version_path(), bottle.version(here))
bottle.write(heartbeat, tostring(os.time()))

local states, dirs, ports = {}, {}, {}
local apps -- connected app clients, nil until the first look
local queue, queued = {}, {}
local shown = bottle.load_shown() -- the one note on screen
local opening -- true while a note pane is being created

-- Every pane that is in a tab, as block ID -> session ID. nil if Rex did not say.
local function panes()
  local list = rex.call("session.list")
  if not list then return nil end
  local found = {}
  for _, s in ipairs(list.sessions or {}) do
    local view = rex.call("session.view", { session_id = s.session_id })
    if not view then return nil end
    for _, w in ipairs(view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          found[b.block_id] = s.session_id
        end
      end
    end
  end
  return found
end

-- The tab of a pane. If the pane is gone: the active tab of its session, or of any.
local function tab_for(session_id, block_id)
  local found, err = rex.session.describe_block { session_id = session_id, block_id = block_id }
  if found and found.block and found.block.window_id then
    return session_id, found.block.window_id
  end
  local list = rex.call("session.list")
  local session, window
  for _, s in ipairs((list and list.sessions) or {}) do
    local view = rex.call("session.view", { session_id = s.session_id })
    if view and view.active_window_id and (not window or s.session_id == session_id) then
      session, window = s.session_id, view.active_window_id
    end
  end
  return session, window, err
end

local function open(id, note, origin_session, origin)
  local session_id, window_id, err = tab_for(origin_session, origin)
  if not window_id then return nil, err or "no tab to show it in" end
  local result = bottle.data_dir() .. "/result-" .. id
  os.remove(result)
  local args = rex.json.encode {
    session = session_id,
    window = window_id,
    command = {
      "/bin/sh",
      "-c",
      NOTE,
      "sh",
      bottle.color(note, bottle.config()),
      bottle.header(note),
      bottle.clean(note.text),
      result,
    },
  }
  local r, run_err = rex.exec { "rex", "do", here .. "open.lua", "-s", session_id, "--args", args }
  local pane = r and r.ok and r.stdout:match("block:[%x%-]+")
  if not pane then return nil, run_err or (r and r.stderr) end
  return { id = id, session = session_id, block = pane, origin = origin, result = result }
end

local function show_next()
  while not shown and not opening and #queue > 0 do
    local item = table.remove(queue, 1)
    queued[item.id] = nil
    local note = bottle.load(item.id)
    if note then
      opening = true
      -- An error must not leave "opening" set: no note would open again.
      local ok, opened, why = pcall(open, item.id, note, item.session, item.block)
      opening = false
      if ok and opened then
        shown = opened
        bottle.save_shown(shown)
      else
        print("could not open a note: " .. tostring(ok and why or opened))
        note.snooze = os.time() + 60 -- try again, the moment may not come back
        bottle.save(item.id, note)
      end
    end
  end
end

-- A queued note is saved as due, so that a restarted recorder still opens it.
local function enqueue(id, note, session_id, block_id)
  if queued[id] or (shown and shown.id == id) then return end
  note.snooze, note.session, note.block = os.time(), session_id, block_id
  bottle.save(id, note)
  queued[id] = true
  queue[#queue + 1] = { id = id, session = session_id, block = block_id }
end

-- session and block say where to show the note. Without them: where it was written.
local function dispatch(ev, session_id, block_id)
  for _, id in ipairs(bottle.ids()) do
    local note = bottle.load(id)
    if note then
      local due, changed = bottle.step(note, ev)
      if changed then bottle.save(id, note) end
      if due then enqueue(id, note, session_id or note.session, block_id or note.block) end
    end
  end
  show_next()
end

local function port_set(list)
  local set = {}
  for _, p in ipairs(list or {}) do
    set[p.port] = true
  end
  return set
end

local function port_open(port)
  for _, set in pairs(ports) do
    if set[port] then return true end
  end
  return false
end

local function watch_devices()
  local r = rex.call("client.list", { kinds = { "app" } })
  if not r then return end
  local now = {}
  for _, c in ipairs(r.clients or {}) do
    if c.connection_state ~= "lost" then
      now[c.client_id] = true
      if apps and not apps[c.client_id] and c.info then
        dispatch { kind = "device", platform = c.info.platform }
      end
    end
  end
  apps = now
end

-- A program that ended while the recorder was stopped still counts.
local function watch_program(id, note)
  if note.snooze > 0 then return end
  if note.armed then
    local r = rex.exec { "ps", "-p", note.target }
    if r and not r.ok and bottle.step(note, { kind = "exit", pid = note.target }) then
      enqueue(id, note, note.session, note.block)
    end
  else -- kept: wait for the next program in the same pane
    local pid = bottle.program(bottle.block_call(note.session, note.block, "process"))
    if pid then
      note.target, note.armed = pid, true
      bottle.save(id, note)
    end
  end
end

-- Done deletes. Snooze waits. Keep, or closing the pane, waits for the next time.
local function answer(key)
  local note = bottle.load(shown.id)
  if note then
    if key == "d" then
      os.remove(bottle.note_path(shown.id))
    else
      local wait = math.floor(bottle.config().snooze_minutes * 60)
      note.snooze = key == "s" and os.time() + wait or 0
      note.armed = false -- folder: leave again. exit: wait for the next program.
      note.block, note.session = shown.origin, shown.session
      bottle.save(shown.id, note)
    end
  end
  os.remove(shown.result)
  shown = nil
  bottle.save_shown(nil)
end

local function tick()
  -- "Bottle: stop the recorder", or a newer recorder, took the owner file.
  if bottle.read(bottle.owner_path()) ~= token then return rex.stop() end
  bottle.write(heartbeat, tostring(os.time()))
  -- Look at the panes first: a note pane writes its answer before it closes.
  -- A note can open while Rex answers, so only judge the one that was there before.
  local before = shown
  local placed = panes()
  if shown and shown == before then
    local key = bottle.read(shown.result)
    if key and key ~= "" then
      answer(key)
    elseif placed and not placed[shown.block] then
      answer("k")
    end
  end
  for _, id in ipairs(bottle.ids()) do
    local note = bottle.load(id)
    if note then
      -- A closed pane counts as leaving its folder. Plain shells send no exit event.
      if placed and not placed[note.block] then
        local _, changed = bottle.step(note, { kind = "gone", block = note.block })
        if changed then bottle.save(id, note) end
      end
      if note.moment == "exit" then watch_program(id, note) end
      if note.snooze > 0 and os.time() >= note.snooze then
        enqueue(id, note, note.session, note.block)
      end
    end
  end
  if placed then
    for block in pairs(ports) do
      if not placed[block] then ports[block] = nil end
    end
  end
  watch_devices()
  show_next()
end

-- What the panes were doing before the recorder started.
local function seed()
  for block, session in pairs(panes() or {}) do
    local r = bottle.block_call(session, block, "pwd")
    if r and r.pwd then dirs[block] = bottle.path(r.pwd) end
    local p = bottle.block_call(session, block, "ports")
    if p then ports[block] = port_set(p.ports) end
    local s = bottle.block_call(session, block, "program_status")
    for _, record in ipairs((s and s.records) or {}) do
      states[block .. "/" .. (record.id or "")] = record.state
    end
  end
  for _, id in ipairs(bottle.ids()) do
    local note = bottle.load(id)
    if note and dirs[note.block] then
      local _, changed =
        bottle.step(note, { kind = "pwd", block = note.block, dir = dirs[note.block] })
      if changed then bottle.save(id, note) end
    end
  end
end

rex.on("terminal.program_status_changed", function(ctx, ev)
  local state = ev.record and ev.record.state
  if not state then return end
  local key = ctx.block_id .. "/" .. (ev.id or "")
  local before = states[key]
  states[key] = state
  if bottle.finished(before, state) then
    dispatch({ kind = "finished", block = ctx.block_id }, ctx.session_id, ctx.block_id)
  end
end)

rex.on("terminal.pwd_changed", function(ctx, ev)
  if type(ev.pwd) ~= "string" then return end
  local dir, was = bottle.path(ev.pwd), dirs[ctx.block_id]
  dirs[ctx.block_id] = dir
  dispatch(
    { kind = "pwd", block = ctx.block_id, dir = dir, was = was },
    ctx.session_id,
    ctx.block_id
  )
end)

rex.on("terminal.ports_changed", function(ctx, ev)
  local now, opened = port_set(ev.ports), {}
  for port in pairs(now) do
    if not port_open(port) then opened[#opened + 1] = port end
  end
  ports[ctx.block_id] = now
  for _, port in ipairs(opened) do
    dispatch({ kind = "port", port = port }, ctx.session_id, ctx.block_id)
  end
end)

-- The script is attached to the sessions only after it starts to listen, so
-- nothing may ask about a pane before that.
rex.after(0, seed)
rex.every(1, tick)
print("Message in a Bottle: recorder running. Press Ctrl-C to stop.")
