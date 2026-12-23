-- Message in a Bottle: the actions.
-- Installed:  require("plugins.rex-bottle").setup()
-- From a copy:  dofile("/path/to/rex-bottle/init.lua")
local here = debug.getinfo(1, "S").source:match("^@?(.*/)") or "./"
local bottle = dofile(here .. "bottle.lua")

local M = {}

-- problem: what went wrong while loading, shown with the waiting notes.
local function register(cfg, problem)
  local start_error
  -- Refuses to run outside a pane. Returns true if the recorder runs.
  local function guard(ctx)
    if not (ctx.block_id and ctx.session_id) then error("Run this from a terminal pane.", 0) end
    return bottle.start(here)
  end

  local drafts = {} -- refused input by prompt, offered again for editing

  local function ask(running, label, hint)
    local draft = drafts[label] or {}
    local title = label
    -- The count is of the refused text: it cannot follow the typing.
    if draft.length and draft.length > bottle.MAX_TEXT then
      title = title .. " (" .. draft.length .. " of " .. bottle.MAX_TEXT .. ")"
    end
    if not running then title = title .. " (recorder is NOT running)" end
    local text, why = rex.ui.input { title = title, placeholder = hint, value = draft.typed }
    if not text then
      if why == "cancelled" then return nil end
      error("Could not ask for the note: " .. tostring(why), 0)
    end
    return text
  end

  -- Saves a note. If it is refused, the next prompt starts with what was typed.
  local function add(label, typed, ctx, moment, target, text, color)
    local ok, err = pcall(bottle.add, ctx, moment, target, text, color)
    drafts[label] = not ok and { typed = typed, length = bottle.length(bottle.clean(text)) } or nil
    if not ok then error(err, 0) end
  end

  -- One prompt at most: Rex cancels a second prompt opened straight after the first.
  local function write_note(ctx, key, preset)
    local running = guard(ctx)
    local moment, target = bottle.TARGETS[key](ctx, preset)
    local fixed = preset and preset.text
    local text = fixed or ask(running, "Your note", "Up to " .. bottle.MAX_TEXT .. " characters")
    if not text then return end
    add("Your note", text, ctx, moment, target, text, preset and preset.color)
    -- No prompt carried the warning, so say it now.
    if fixed and not running then error("Note saved, but the recorder is NOT running.", 0) end
  end

  local function action(name, title, description, run)
    rex.action { name = name, title = title, description = description, run = run }
  end

  local function moment_action(key, title, description)
    action(
      "bottle_" .. key,
      cfg.titles[key] or title,
      description,
      function(ctx) write_note(ctx, key) end
    )
  end

  moment_action(
    "agent",
    "Bottle: when agent finishes",
    "A note that opens when the agent in this pane finishes"
  )
  moment_action(
    "folder",
    "Bottle: when I come back here",
    "A note that opens when you return to this folder"
  )

  action(
    "bottle_port",
    cfg.titles.port or "Bottle: when a port opens",
    "Type the port, a space, then the note",
    function(ctx)
      local label = "Port and note, such as: 5432 Load the data"
      local input = ask(guard(ctx), label, "Port, then up to " .. bottle.MAX_TEXT .. " characters")
      if not input then return end
      local port, text = bottle.port_note(input)
      if not port then error("Type the port, a space, then the note.", 0) end
      add(label, input, ctx, "port", port, text)
    end
  )

  moment_action(
    "exit",
    "Bottle: when this program exits",
    "A note that opens when the program in this pane ends"
  )
  moment_action(
    "mac",
    "Bottle: when I connect from my Mac",
    "A note that opens when Rex on a Mac connects"
  )
  moment_action(
    "iphone",
    "Bottle: when I connect from my iPhone",
    "A note that opens when Rex on an iPhone connects"
  )

  for i, preset in ipairs(cfg.presets) do
    action(
      "bottle_preset_" .. i,
      preset.title,
      preset.text and ("Saves: " .. preset.text) or "A note with its moment already set",
      function(ctx) write_note(ctx, preset.moment, preset) end
    )
  end

  action(
    "bottle_waiting",
    "Bottle: show waiting notes",
    "The notes that wait. Selecting one deletes it",
    function()
      local running = bottle.start(here)
      bottle.prepare()
      local items = {}
      for _, id in ipairs(bottle.ids()) do
        local note = bottle.load(id)
        if note then
          items[#items + 1] = { id = id, title = note.text, subtitle = bottle.describe(note) }
        end
      end
      local title = #items == 0 and "No bottles waiting" or "Select a bottle to delete it"
      title = title
        .. " ("
        .. bottle.status(running, bottle.version(here), bottle.read(bottle.recorder_version_path()))
        .. ")"
      local _, config_error = bottle.config()
      if config_error then title = title .. ". Config error: " .. config_error end
      if problem then title = title .. ". Error: " .. problem end
      -- A later command may have started the recorder.
      if start_error and not running then title = title .. ". " .. start_error end
      local id = rex.ui.pick {
        title = title,
        items = items,
      }
      if id then os.remove(bottle.note_path(id)) end
    end
  )

  action(
    "bottle_stop",
    "Bottle: stop the recorder",
    "Stops the recorder until your next Bottle command or config reload",
    function() bottle.stop() end
  )

  -- Start with Rex. The delay lets a starting server accept the connection, and
  -- lets the heartbeat of a recorder from before a restart expire.
  if cfg.autostart then
    -- A raised error would stop the rest of init.lua.
    local ok, started, err = pcall(bottle.spawn, here, 6)
    if not (ok and started) then
      start_error = "Cannot start the recorder: " .. tostring(ok and err or started)
    end
  end
end

-- options: the same keys as the config file.
function M.setup(options)
  local ok, err = pcall(bottle.save_options, options)
  register(bottle.config(), not ok and "cannot save the setup() options: " .. tostring(err) or nil)
end

-- require() passes the module name, dofile() passes nothing.
if not ... then M.setup() end

return M
