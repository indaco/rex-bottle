-- Opens one note pane, then exits. The Mac app draws a new pane only after the
-- client that created it disconnects, and the recorder never does.
local layer, err = rex.session.new_layer {
  session_id = rex.args.session,
  window_id = rex.args.window,
  bounds = { 0.6, 0.05, 0.35, 0.25 },
  focus = false,
  layout = rex.layout.block {
    flavor = "com.superlogical.terminal.shell",
    options = { shell = "none", command = rex.args.command, exit = { on_completion = true } },
  },
}
if not layer then error(tostring(err), 0) end
print(layer.block_ids[1])
