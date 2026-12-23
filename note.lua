-- Lets an agent, or a script, leave a note from its pane:
--   rex do note.lua when=agent text="Check the diff" from=Claude
--   rex do note.lua when=port port=5432 text="Load the data"
local here = debug.getinfo(1, "S").source:match("^@?(.*/)") or "./"
local bottle = dofile(here .. "bottle.lua")

-- Without REX_BLOCK, Rex would use the focused pane, which can be another one.
local block = os.getenv("REX_BLOCK")
if not block then error("Run this in a Rex pane: REX_BLOCK is not set.", 0) end

local request, why = bottle.request(rex.args)
if not request then error(why, 0) end

local ctx = { block_id = block }
local list, err = rex.call("session.list")
if not list then error("Could not list the sessions: " .. tostring(err), 0) end
for _, s in ipairs(list.sessions or {}) do
  local found = rex.session.describe_block { session_id = s.session_id, block_id = block }
  if found and found.block then
    ctx.session_id = s.session_id
    break
  end
end
if not ctx.session_id then error("Rex has no pane " .. block, 0) end

local moment, target = bottle.TARGETS[request.key](ctx, request)
bottle.add(ctx, moment, target, request.text, nil, request.from)

print("Bottle saved: " .. bottle.describe({ moment = moment, target = target, snooze = 0 }))
-- The recorder is not started here: a user who stopped it expects it to stay off.
if not bottle.recorder_running() then
  print("The recorder is NOT running. The note waits until it runs again.")
end
