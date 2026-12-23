# Automation: driving SKradle by commands

A script or an AI agent can use and test SKradle without the mouse, without a visible window and mostly without pictures.
`skradle ctl` starts a **separate** SKradle that renders off screen, tells what is on screen as text, and prints what each
action changed.

```sh
scripts/ctl.sh start --sample          # builds, then starts it (without --sample: this computer's game and live feeds)
scripts/ctl.sh script <<'END'
go mods
click "checkbox:Enable Damage Numbers"
wait "Turn on 1 mod"
click "Allow and turn on"
END
scripts/ctl.sh stop
```

```text
> click "checkbox:Enable Damage Numbers"
+ #85 dialog "Turn on 1 mod(s) with code?"
+ #88 button "Cancel"
+ #89 button "Allow and turn on"
```

`scripts/ctl.sh help` lists the commands. `scripts/ctl.sh` is `target/release/skradle ctl` after an up-to-date check.

## Notes on the commands

- **Targets** are a number from a snapshot (`#12`) or a name. Controls win over plain text, an exact name over a part of
  one; `button:Save` asks for a role, `field:` is any field. Several matches are an error that lists them (`--nth`).
- **`click` is a real click**: it scrolls the element into view and refuses, with the reason, when it is disabled, covered
  or behind a dialog. `press` is the screen reader's action and skips those checks.
- **After an action** the reply waits until the window is still, then lists `+` new, `-` gone and `!` events: toasts and
  other announcements, QML warnings, and what was held back. For work in the background use `wait`.
- **`[unnamed]`** marks an element a screen reader cannot name, which is a bug in the QML.
- **`state NAME`** (with `--sample`) jumps to any state of the screenshot run, such as `mods-code` or `srv-failed`.
- **`get`** reads the QML singletons (`ModsModel.busy`, `ServerHost.status`) and `Window`; it cannot change them.
- Elements have English names whatever the system language is, unless the run's own Language setting is changed.
- `--session NAME` before the command runs several side by side; `--profile DIR` keeps the folders.

## What it cannot reach

- **Nothing of the player's**: settings, mods, server, logs and downloads live in the session's folder
  (`<cache dir>/SKradle/control/<session>`, owner only), deleted by `stop`. `samples/` in it holds mod files to drop.
  `SKRADLE_MODS_DIR` and `SKRADLE_SERVER_DIR` still apply when set.
- **Pictures and text can still show this computer**: Settings names the real game folder, with `--sample` too. Do not publish
  them unchecked.
- **Nothing outside the app**: links, folders and the update installer are reported (`would-open`, `held-back`), not
  opened. So are starting the game or an editor and *Reset game files*, unless started with `--allow-game`. No crash
  reports, no Discord.
- **Not the SKradle you play with**: control mode is only for a run started with `--control`, which is what `ctl start`
  does. It listens on a local socket only your user can open, never the network, and ends after 30 minutes without a
  command (`--idle-minutes`).

Off screen there is no web view ("My server" and Tools fall back to the browser) and no tray icon. `start --window` shows a
normal window instead; there the system's file panels cannot be answered with `choose`, and *Copy* uses the real
clipboard. The packaged apps do not ship Qt's off-screen plugin, so they need `--window`.

## MCP server

`skradle mcp` offers the same over the Model Context Protocol on standard input and output: `skradle_start`,
`skradle_run` (a script of the commands above), `skradle_snapshot`, `skradle_grab` (returns the picture) and
`skradle_stop`. The repository's `.mcp.json` registers it for Claude Code; build once first
(`scripts/build.sh --release`). Each server has a session of its own and ends it when the client disconnects.

## How it works

`app/cpp/control.cpp` runs inside the app: it walks the Qt Quick items and their accessibility data, and delivers mouse,
key and drop events to the window. `app/src/control/` is the client, the command grammar and the MCP server. They talk in
JSON lines over the socket named in the session's `control.json`.

`scripts/smoke.sh` (part of `scripts/check.sh` and CI) drives a few flows, every screenshot state and the MCP server.
