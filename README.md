# rex-bottle (Message in a Bottle)

[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![Rex 1.0.1](https://img.shields.io/badge/Rex-1.0.1-6f42c1)](https://www.superlogical.com/rex)
[![Lua 5.1](https://img.shields.io/badge/Lua-5.1-2C2D72?logo=lua)](https://www.lua.org/manual/5.1/)

**The things you learn during work come back at the moment they are useful.**

Leave a one-line note in Rex. Select the moment when the note opens. The note waits, then opens where you work.

![Simulated demo: a note is left while an agent works, and opens when the agent finishes](assets/rex-bottle-demo.gif)

## Why

A reminder starts at a time, but work starts again at a moment. A TODO file helps only if you remember to open it. This plugin is for people who often change projects, servers and coding agents.

## Examples

**Examine the work of an agent.** An agent changes your login code, and you want to check one thing later.

1. In the pane of the agent, select **Bottle: when agent finishes**.
2. Type `Check the auth tests, it tends to skip them` and press Return.
3. Work in a different pane. The note opens when the agent finishes.
4. Check the tests, then click the note and press `d`.

**Continue a project after the weekend.** A database migration is not complete on Friday evening.

1. In the project folder, select **Bottle: when I come back here**.
2. Type `Do not run the seed script. Next: step 4` and press Return.
3. Leave the folder.
4. On Monday, go into the folder again. The note opens.

**Get a note from your agent.** The agent finds a problem that you must examine later.

1. The agent runs [the note command](#notes-from-agents) with `when=folder`.
2. You leave the folder.
3. You go into the folder again. The note opens, with the name of the agent.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/indaco/rex-bottle/main/install.sh | sh
```

The script does these steps:

1. It downloads the latest release, the highest `vX.Y.Z` tag, into `~/.config/rex/plugins/rex-bottle`.
2. It keeps a copy of your `init.lua` in `init.lua.rex-bottle.bak`.
3. It adds `require("plugins.rex-bottle").setup()` to `init.lua`.
4. It runs `rex config check`. If the check fails, it restores `init.lua` and the old plugin.
5. It runs `rex config reload`.

To update the plugin, run the same command again. The update replaces the plugin folder, so your changes in that folder are lost.

To use a copy of this folder, add this line to `init.lua`, then run `rex config reload`:

```lua
dofile("/path/to/rex-bottle/init.lua")
```

When Rex loads `init.lua`, the plugin starts the recorder in the background. The recorder is the process that waits for the moments. The command `rex config check` also loads the file, so it starts the recorder too.

To add your own commands, see [Options](#options).

## Use

1. Open the command palette and select one of these commands.
2. Type the note, 200 characters or fewer, and press Return. If the note is longer, run the command again: the box holds your text, and the title shows its length.

| Command                               | The note opens when                                    |
| ------------------------------------- | ------------------------------------------------------ |
| Bottle: when agent finishes           | The agent in this pane finishes its work.              |
| Bottle: when I come back here         | You leave this folder, then go into it or a subfolder. |
| Bottle: when a port opens             | A program in a pane opens the port.                    |
| Bottle: when this program exits       | The program in this pane stops.                        |
| Bottle: when I connect from my Mac    | Rex on a Mac connects to the server.                   |
| Bottle: when I connect from my iPhone | Rex on an iPhone connects to the server.               |

For the port command, type the port, a space, then the note. An example is `5432 Load the test data`.

An agent can also [leave a note](#notes-from-agents).

Your [presets](#options) are also in the palette. A preset with a fixed text saves the note immediately.

Select **Bottle: show waiting notes** to see the notes that wait. If you select a note in this list, the plugin deletes it. The title of this list shows the version and the recorder status.

Select **Bottle: stop the recorder** to stop the recorder. Your next Bottle command or `rex config reload` starts it again.

The note floats above your panes. It does not take the keyboard. A colored header shows the moment.

Click the note, then press one of these keys:

| Key | Action | Result                                            |
| --- | ------ | ------------------------------------------------- |
| `d` | Done   | The note is deleted.                              |
| `s` | Snooze | The note opens again after `snooze_minutes` (10). |
| `k` | Keep   | The note waits for its moment to occur again.     |

If you close the note pane, the result is the same as Keep. A note does not expire.

## Principles

- **The note does not take the keyboard:** you can continue to type.
- **One time, then silent:** a note opens again only if you select Snooze or Keep.
- **One note at a time:** other notes wait in a queue.
- **Local and readable:** notes are plain text on your machine, with no account.
- **Safe to show:** the plugin removes terminal control codes from the note text.

This plugin is not a notes app, a task manager or a calendar. It has no tags, folders, due dates or sync.

## Notes from agents

An agent, or a script, can leave a note from its pane:

```sh
rex do ~/.config/rex/plugins/rex-bottle/note.lua when=agent text="Check the diff" from=Claude
```

| Argument | Value                                                | Default    |
| -------- | ---------------------------------------------------- | ---------- |
| `when`   | `agent`, `folder`, `port`, `exit`, `mac` or `iphone` | required   |
| `text`   | The note, 200 characters or fewer.                   | required   |
| `port`   | A port number. Use it with `when=port`.              | none       |
| `from`   | The name of the writer, 40 characters or fewer.      | `an agent` |

The note shows the name of the writer. A note for a port opens only when the port opens. It does not open if the port is already open.

The command saves the note, but it does not start the recorder. If the recorder is stopped, the command tells you.

To tell your agents about the command, add this text to `AGENTS.md` or `CLAUDE.md`:

```text
To leave me a short note for later, run:
rex do ~/.config/rex/plugins/rex-bottle/note.lua when=agent text="..." from=<your name>
Use when=folder to show the note when I return to this folder.
```

If you use a copy of this folder, use the path of its `note.lua`.

## Options

All options are optional. Put them in `~/.config/rex/rex-bottle.lua`. If `XDG_CONFIG_HOME` is set, the file is `$XDG_CONFIG_HOME/rex/rex-bottle.lua`.

```lua
return {
  autostart = true,
  snooze_minutes = 10,
  colors = { agent = "red" },
  titles = { agent = "Bottle: after the agent" },
  presets = {
    { title = "Bottle: database is up", moment = "port", target = 5432, color = "green" },
    { title = "Bottle: run the tests", moment = "agent", text = "Run the tests" },
  },
}
```

| Option           | Default              | Function                                 |
| ---------------- | -------------------- | ---------------------------------------- |
| `autostart`      | `true`               | Starts the recorder when Rex loads.      |
| `snooze_minutes` | `10`                 | The time before a snoozed note returns.  |
| `colors`         | See the next table   | The header color for each moment.        |
| `titles`         | The names in **Use** | The command name for each moment.        |
| `presets`        | None                 | Your commands with a moment already set. |

| Moment   | Command                               | Default color |
| -------- | ------------------------------------- | ------------- |
| `agent`  | Bottle: when agent finishes           | `cyan`        |
| `folder` | Bottle: when I come back here         | `yellow`      |
| `port`   | Bottle: when a port opens             | `green`       |
| `exit`   | Bottle: when this program exits       | `magenta`     |
| `mac`    | Bottle: when I connect from my Mac    | `blue`        |
| `iphone` | Bottle: when I connect from my iPhone | `blue`        |

The colors are `red`, `green`, `yellow`, `blue`, `magenta` and `cyan`.

A preset has these keys:

| Key      | Necessary       | Function                                              |
| -------- | --------------- | ----------------------------------------------------- |
| `title`  | Yes             | The command name.                                     |
| `moment` | Yes             | One of the moments.                                   |
| `target` | For `port` only | The port number.                                      |
| `color`  | No              | The header color of this note.                        |
| `text`   | No              | The note, 200 characters or fewer. The command saves it and asks for no input. |

You can also give the same keys to `setup` in `init.lua`. A key given to `setup` wins over the same key in the file.

```lua
require("plugins.rex-bottle").setup({ snooze_minutes = 5 })
```

After you change `titles` or `presets`, run `rex config reload`. The other options apply to the next note that opens.

If the file has an error, the plugin ignores the bad part. **Bottle: show waiting notes** shows the error.

## Supported clients

| Client  | Status |
| ------- | ------ |
| Mac app | Tested |
| iPhone  | Tested |

The tests use a Rex 1.0.1 server on macOS.

## What it reads and runs

The plugin reads:

- The list of sessions and panes.
- The folder, program status, ports and program of each pane.
- The list of connected apps.
- The `REX_BLOCK` variable, when an agent leaves a note.
- The optional file `rex-bottle.lua`. This file is Lua code, so it runs.

The plugin runs `mkdir`, `chmod`, `ls`, `ps`, `sleep`, `stty`, `dd`, `rex` and `/bin/sh`. It uses `/bin/sh` to show a note.

Each note is a plain text file in `~/.local/share/rex-bottle/notes/`. If `XDG_DATA_HOME` is set, the plugin uses that folder. The plugin does not send data to the network.

## Limits

- The recorder does not see most moments that occur while it is stopped.
- The folder command needs a shell that reports its folder to Rex.
- Rex can report a new port some minutes after it opens.
- A note for the end of an agent stays with its pane. If you close the pane, the note does not open.
- After you change the code of a copy, select **Bottle: stop the recorder**, then run `rex config reload`.

## Tests

Run the Lua tests with `lua5.1` or with `rex do`. The last command tests the install script.

```sh
lua5.1 tests/run.lua
lua5.1 tests/recorder.lua
sh tests/install.sh
```

With Rex, use `rex do tests/run.lua` and `rex do tests/recorder.lua`.

## Contributing

The Git hooks need [prek](https://github.com/j178/prek), [luacheck](https://github.com/lunarmodules/luacheck) and `rex`. Install them once:

```sh
prek install
```

The hooks check that commit messages follow [Conventional Commits](https://www.conventionalcommits.org/), format and lint on each commit, and run the tests before each push. The configuration is in `prek.toml`.

## License

This project uses the [MIT](LICENSE).
