-- lua5.1 tests/run.lua   (or: rex do tests/run.lua)
local here = debug.getinfo(1, "S").source:match("^@?(.*/)") or "./"
local bottle = dofile(here .. "../bottle.lua")

local function eq(got, want, what)
  if got ~= want then error(what .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

eq(bottle.clean("a\27[31mb\n\194\155c"), "a[31mbc", "clean")
eq(bottle.clean("\194\27\155x"), "x", "clean split C1")
eq(bottle.clean("caffè"), "caffè", "clean keeps accents")
eq(bottle.path("file://host/a%20b/"), "/a b", "URL")
eq(bottle.path("/a/b"), "/a/b", "plain path")
eq(bottle.under("/a/b", "/a"), true, "subfolder")
eq(bottle.under("/ab", "/a"), false, "sibling")

eq(bottle.finished("working", "done"), true, "done")
eq(bottle.finished("done", "done"), false, "done twice")
eq(bottle.finished("working", "idle"), true, "idle after work")
eq(bottle.finished(nil, "idle"), false, "idle at start")
eq(bottle.finished("working", "blocked"), false, "blocked")

local function note(moment, target)
  return {
    moment = moment,
    target = target,
    block = "p1",
    session = "s",
    armed = false,
    snooze = 0,
    text = "x=y",
  }
end

local n = bottle.decode(bottle.encode(note("folder", "/a")))
eq(n.text, "x=y", "round trip")
eq(n.armed, false, "round trip armed")
eq(n.snooze, 0, "round trip snooze")
eq(bottle.decode("junk"), nil, "junk")

eq(bottle.step(note("agent", "p1"), { kind = "finished", block = "p1" }), true, "agent here")
eq(bottle.step(note("agent", "p1"), { kind = "finished", block = "p2" }), false, "agent elsewhere")

n = note("folder", "/a")
eq(bottle.step(n, { kind = "pwd", block = "p1", dir = "/a" }), false, "not before leaving")
eq(n.armed, false, "still here")
bottle.step(n, { kind = "pwd", block = "p2", dir = "/tmp" })
eq(n.armed, false, "another pane does not arm")
bottle.step(n, { kind = "pwd", block = "p1", dir = "/tmp" })
eq(n.armed, true, "armed after leaving")
eq(
  bottle.step(n, { kind = "pwd", block = "p2", dir = "/a", was = "/a" }),
  false,
  "was already there"
)
eq(bottle.step(n, { kind = "pwd", block = "p1", dir = "/a/sub", was = "/tmp" }), true, "came back")
n.snooze = 1
eq(bottle.step(n, { kind = "pwd", block = "p1", dir = "/a" }), false, "snoozed")

n = note("folder", "/a")
bottle.step(n, { kind = "gone", block = "p1" })
eq(n.armed, true, "closing the pane arms")

eq(bottle.step(note("port", "5432"), { kind = "port", port = 5432 }), true, "port")
eq(bottle.step(note("port", "5432"), { kind = "port", port = 80 }), false, "other port")
n = note("exit", "42")
eq(bottle.step(n, { kind = "exit", pid = "42" }), false, "exit not armed")
n.armed = true
eq(bottle.step(n, { kind = "exit", pid = "42" }), true, "exit")
eq(bottle.step(note("device", "ios"), { kind = "device", platform = "ios" }), true, "iPhone")
eq(bottle.step(note("device", "ios"), { kind = "device", platform = "macos" }), false, "Mac")

local port, text = bottle.port_note("5432 Load the data")
eq(port, "5432", "port number")
eq(text, "Load the data", "port text")
eq(bottle.port_note("Load the data"), nil, "no port")
eq(bottle.port_note("70000 x"), nil, "port too large")

eq(bottle.program({ foreground = { pid = 7, name = "node" } }), "7", "program")
eq(bottle.program({ foreground = { pid = 7, name = "zsh" } }), nil, "shell")
eq(bottle.program(nil), nil, "no process")
eq(bottle.describe(note("device", "ios")), "when I connect from my iPhone", "describe")

-- Config file.
local path = os.tmpname()
local function config(source)
  local f = assert(io.open(path, "w"))
  f:write(source)
  f:close()
  return bottle.config(path)
end

local cfg, err = bottle.config(path .. ".none")
eq(err, nil, "no file")
eq(cfg.snooze_minutes, 10, "default snooze")
eq(cfg.autostart, true, "default autostart")
eq(config("return { autostart = false }").autostart, false, "autostart off")
eq(cfg.colors.agent, "cyan", "default color")
for _, source in ipairs { "return {", "return 5", "error('x')" } do
  cfg, err = config(source)
  eq(type(err), "string", "broken: " .. source)
  eq(cfg.snooze_minutes, 10, "defaults after: " .. source)
end
cfg, err = config([[return { colors = "red", titles = 3, presets = 5, snooze_minutes = "1" }]])
eq(#cfg.presets, 0, "wrong types")
eq(type(err), "string", "wrong types reported")
cfg, err = config([[return { snooze_minutes = 2, colors = { agent = "red", port = "pink" },
  titles = { agent = "After the agent" }, presets = {
    { title = "db", moment = "port", target = 5432, color = "green" },
    { title = "no target", moment = "port" },
    { moment = "agent" },
    { title = "tests", moment = "agent", text = "Run the tests" },
  } }]])
eq(cfg.snooze_minutes, 2, "snooze")
eq(cfg.colors.agent, "red", "own color")
eq(cfg.colors.port, "green", "bad color keeps the default")
eq(cfg.titles.agent, "After the agent", "title")
eq(#cfg.presets, 2, "bad presets skipped")
eq(cfg.presets[1].target, "5432", "port as text")
eq(cfg.presets[2].text, "Run the tests", "preset text")
eq(err:find("preset 2", 1, true) ~= nil, true, "preset error named")
config([[return { snooze_minutes = 2, colors = { agent = "red" } }]])
cfg = bottle.config(path, { colors = { port = "blue" }, autostart = false })
eq(cfg.colors.agent, "red", "file color stays")
eq(cfg.colors.port, "blue", "setup color wins")
eq(cfg.autostart, false, "setup option")
eq(cfg.snooze_minutes, 2, "file option stays")
config("return {")
cfg, err = bottle.config(path, { snooze_minutes = 3 })
eq(cfg.snooze_minutes, 3, "setup options survive a broken file")
eq(type(err), "string", "broken file still reported")
os.remove(path)

n = note("device", "ios")
eq(bottle.key(n), "iphone", "key")
eq(bottle.color(n, cfg), "34", "moment color")
n.color = "red"
eq(bottle.color(bottle.decode(bottle.encode(n)), cfg), "31", "note color")
eq(bottle.decode(bottle.encode(note("agent", "p1"))).color, nil, "no color")
eq(bottle.header(note("folder", "/a\27")), "back in /a", "header is clean")

eq(bottle.version(here .. "../"):match("^%d+%.%d+%.%d+$") ~= nil, true, "version file")
eq(bottle.version(here .. "none/"), "unknown", "no version file")
eq(bottle.status(true, "1.0.0", "1.0.0"), "v1.0.0, recorder running", "running")
eq(bottle.status(true, "1.0.0", nil):find("old", 1, true) ~= nil, true, "old recorder")
eq(bottle.status(false, "1.0.0", "1.0.0"), "v1.0.0, recorder is NOT running", "stopped")

local agent = bottle.request({ when = "port", port = 5432, text = "a\nb\27", from = "x\ny=1" })
eq(agent.text, "a b", "lines join")
eq(agent.from, "x y=1", "from is one line")
eq(agent.target, "5432", "port target")
eq(bottle.request({ when = "agent", text = 123 }).text, "123", "number text")
eq(bottle.request({ when = "agent", text = "x" }).from, "an agent", "default from")
eq(bottle.request({ when = "agent", text = string.rep("è", 200) }) ~= nil, true, "200 characters")
for what, args in pairs({
  ["long text"] = { when = "agent", text = string.rep("a", 201) },
  ["long from"] = { when = "agent", text = "x", from = string.rep("a", 41) },
  ["no text"] = { when = "agent", text = " " },
  ["unknown moment"] = { when = "soon", text = "x" },
  ["no port"] = { when = "port", text = "x" },
  ["bad port"] = { when = "port", port = 70000, text = "x" },
}) do
  eq(bottle.request(args), nil, what)
end
local signed = note("agent", "p1")
signed.from = "Claude"
eq(bottle.decode(bottle.encode(signed)).from, "Claude", "from is saved")
eq(bottle.header(signed), "agent finished - from Claude", "header names the writer")
eq(bottle.describe(signed), "when the agent finishes, from Claude", "list names the writer")

eq(bottle.clean("\194\194\194\155\155\155"), "", "clean nested C1")
eq(bottle.describe(note("folder", "/a\27")), "back in /a", "list is clean")
eq(bottle.decode(bottle.encode(note("soon", "x"))), nil, "unknown moment in a file")
local long = string.rep("a", 201)
eq(pcall(bottle.add, {}, "agent", "p1", long), false, "long note refused")
eq(bottle.request({ when = "agent", text = string.rep("\128", 201) }), nil, "stray bytes count")
local due = note("agent", "p1")
due.snooze = 1
eq(bottle.describe(due), "when the agent finishes", "due is not snoozed")
eq(
  #config('return { presets = { { title = "t", moment = "agent", text = "' .. long .. '" } } }').presets,
  0,
  "long preset refused"
)
os.remove(path)

print("all tests passed")
