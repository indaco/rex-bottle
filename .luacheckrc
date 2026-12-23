std = "lua51"
read_globals = { "rex" }
exclude_files = { "bottle_probe.lua" }
-- The fake Rex replaces rex, print and file functions.
files["tests/recorder.lua"] = { globals = { "rex", "print", "io", "os" } }
