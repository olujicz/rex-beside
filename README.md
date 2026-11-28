# rex-beside

Side panes for [Rex](https://www.superlogical.com/rex). Run a command or show
a Markdown file in a pane next to the one you're typing in. Focus stays where
it was.

```
┌──────────────────────────┬─────────────────────┐
│ $ claude                 │ ▲ next dev          │
│ > start the dev server   │   ready on :3000    │
│   and keep fixing the    │   compiled /login   │
│   login bug              │                     │
│                          │                     │
│  (you keep typing here)  │  beside devserver   │
└──────────────────────────┴─────────────────────┘
```

It is built for coding agents. An agent can put a dev server, a test watcher
or the plan it is writing beside itself. You watch while it keeps working.
It works just as well by hand.

- **`beside LABEL -- CMD`** runs a command beside you. Running it again
  with the same label replaces that pane instead of adding another.
- **`beside FILE.md`** shows Markdown beside you in your terminal viewer,
  live-reloading as the file changes.
- **An agent skill** teaches Claude Code and Codex when to use it.

Other Rex Markdown projects such as rex-md-viewer and mddog render Markdown
themselves. rex-beside doesn't: it runs any command in a pane, uses the viewer
you already have, and comes with a skill for agents.

## Demo

From a Rex pane in a clone of this repository:

```sh
demo/run.sh           # pauses a few seconds between steps
demo/run.sh --step    # waits for Enter before each step
```

It works like a coding agent on a small project, in panes beside you: a
live plan, a dev server and a log tail, a test run that fails, a fix and a
passing rerun in the same pane, a pane refused because rex-beside didn't open
it, and a summary piped into the Markdown pane. It runs on a copy of
`demo/project` and closes its panes when it ends; `--keep` leaves them open.

## Requirements

- Rex 0.1.0-preview.25 or later. Rex is a preview, so its API may change.
- macOS or Linux, POSIX `sh`.
- A terminal Markdown viewer for showing Markdown (see [Markdown viewers](#markdown-viewers)).

## Install

### With Amber

[Amber](https://github.com/rawnly/amber) is a plugin manager for Rex. Add
rex-beside to your plugin list:

```lua
amber.setup({
  plugins = {
    { "olujicz/rex-beside", version = "^0.1.0", opts = {}, build = "./install.sh --bin-only" },
  },
})
```

Then run `amber install`. The build step links `beside` into
`~/.local/bin`. `version` follows the release tags (`vX.Y.Z`); leave it out
to track the main branch. See [CHANGELOG.md](CHANGELOG.md).

### By hand

```sh
git clone https://github.com/olujicz/rex-beside ~/.local/share/rex-beside
~/.local/share/rex-beside/install.sh
```

`install.sh` symlinks the `rex-beside` module folder next to your `init.lua` and the
`beside` command into `~/.local/bin`. It doesn't edit `init.lua`. Add this line
yourself, then run `rex config reload`:

```lua
require("rex-beside").setup{}
```

`install.sh --uninstall` removes the links. `--prefix DIR` and
`--config-dir DIR` change where they go.

### The agent skill

Claude Code:

```
/plugin marketplace add olujicz/rex-beside
/plugin install rex-beside@rex-beside
```

Codex:

```sh
codex plugin marketplace add olujicz/rex-beside
codex plugin add rex-beside@rex-beside
```

Start a new session afterwards so the agent loads the skill.

#### Without a marketplace

If plugin marketplaces are blocked where you work, `install-skills.sh` puts
the skill straight into the agents' skill folders: `~/.claude/skills` for
Claude Code and `~/.agents/skills` for Codex. By default it installs for
each agent whose folder (`~/.claude`, `~/.codex`) exists.

From a clone it links the skill, so `git pull` updates it:

```sh
~/.local/share/rex-beside/install-skills.sh
```

Without a clone it downloads the repository and copies the skill:

```sh
curl -fsSL https://raw.githubusercontent.com/olujicz/rex-beside/main/install-skills.sh | sh
```

| Option                         | Meaning                                                                                                          |
| ------------------------------ | ---------------------------------------------------------------------------------------------------------------- |
| `-l LAYOUT`                    | How side panes are arranged; see [Layouts](#layouts). Default `auto`, or `$REX_BESIDE_LAYOUT`.                   |
| `-p right\|below\|left\|above` | Where the first side pane goes. Default `right`.                                                                 |
| `-r PCT`                       | How much space the first side pane gets, in percent. Default 45, or `$REX_BESIDE_RATIO`.                         |
| `-k`                           | Keep the pane open after the command exits.                                                                      |
| `-w`                           | Wait for the command to exit, print what the pane shows and exit with the command's status. The pane stays open. |

Set `REX_BESIDE_TARBALL` to a `.tar.gz` URL or file to download from a
mirror. `install.sh --skills` runs `install-skills.sh` for you.

Any other agent that reads Agent Skills can use
`npx skills add olujicz/rex-beside --skill rex-beside`.

## Usage

With `--`, rex-beside runs a command. Without it, rex-beside shows Markdown.

### Run a command

```sh
beside devserver -- npm run dev
beside tests -p below -r 30 -- cargo watch -x test
beside logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
beside report -k -- git log --oneline -20
beside tests -w -- npm test
```

| Option                         | Meaning                                                                                                          |
| ------------------------------ | ---------------------------------------------------------------------------------------------------------------- |
| `-p right\|below\|left\|above` | Where the pane goes. Default `right`.                                                                            |
| `-r PCT`                       | How much of the space it gets, in percent. Default 45, or `$REX_BESIDE_RATIO`.                                   |
| `-k`                           | Keep the pane open after the command exits.                                                                      |
| `-w`                           | Wait for the command to exit, print what the pane shows and exit with the command's status. The pane stays open. |

Without `-w` it prints the new pane's block ID and returns straight away.
`-w` suits one-shot commands, such as a test run, where you want to watch
the run and the caller needs the result. Outside Rex the command runs in the
current terminal.

rex-beside only replaces panes it opened. If a pane you labelled yourself has
the same label, it refuses and asks for another label.

### Layouts

rex-beside arranges its panes so yours keeps its size:

| Layout   | Arrangement                                                                                                                                                               |
| -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `column` | Side panes stack in a column beside your pane, sharing its height evenly.                                                                                                 |
| `row`    | Side panes sit in a row below your pane, sharing its width evenly.                                                                                                        |
| `mixed`  | Markdown gets a full-height column on the right; commands share a row below your pane.                                                                                    |
| `split`  | Every pane splits your pane, with no arranging.                                                                                                                           |
| `auto`   | The default. Picks `mixed` for a very large pane (200×45 cells or more), `column` when it is wide (156 columns or more), `row` when it is tall but narrow, else `column`. |

A tab keeps the layout of its first side pane, so `-l`, `-p` and `-r` only
matter for that pane: `-p left` or `-p below` gives a column or row on that
side, and `-r` sets its size. Replacing a pane keeps it in its place, and
closing one evens out the rest.

```sh
beside --layout            # the setting, what auto picks here, this tab's layout
beside --arrange mixed     # move this tab's panes into another layout
beside --arrange           # pick the layout again, e.g. after resizing the window
```

`--arrange` moves the open panes without restarting what runs in them. The
agent skill reads `--layout`: when the setting is `auto`, an agent picks a
layout to suit its work (`mixed` for a plan beside commands, `row` for long
log lines) and re-arranges once when the work changes. A layout you set in
`setup{}` or `REX_BESIDE_LAYOUT` is never overridden.

### Show Markdown

```sh
beside PLAN.md              # created if it doesn't exist yet
git log -5 | beside         # piped Markdown
beside -p below -r 30 PLAN.md
beside -v 'glow -p' notes.md
```

There's one Markdown pane per tab, labelled `markdown`. A second file
replaces the first. Piped Markdown goes to one temporary file per pane, so
piping again updates the same pane, and files left for a day are removed.

### Edit files

```sh
beside --edit src/app.ts:42            # the file at line 42
beside --edit app.ts:42:7 README.md    # several files; a column too
beside --edit --no-focus config.toml   # open it, but keep focus here
```

`FILE:LINE` and `FILE:LINE:COL` work as in compiler output and stack
traces; a file whose name contains `:` opens as named. Focus moves to the
editor unless you pass `--no-focus`.

With Neovim there's one editor pane per tab, labelled `editor`. It listens
on a socket, so later files open in the same Neovim at their line, with
`:drop`, and files you have open there, with their unsaved changes, stay.
Any other editor gets one pane per file, labelled `edit:NAME`; opening that
file again focuses its pane instead of restarting the editor.

The editor is the first of `$REX_BESIDE_EDITOR`, `setup{ editor = {...} }`,
`$VISUAL`, `$EDITOR`, `nvim` if installed, else `vi`. Outside Rex the editor
runs in the current terminal.

A bare `beside --close` leaves editor panes alone, and `beside --close
editor` refuses while Neovim has unsaved changes.

### Status

Command panes tell Rex what they are doing, with the
[Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status):
working while the command runs, then done ("Finished in 12s"), error ("Exit
2 after 41s") or idle when you stop it. Rex shows it in its tab and session
indicators, and tools that read program status, such as dashboards, pick it
up too.

```sh
beside --status               # each side pane and its state
beside --tail tests           # a pane's last 20 lines; -n 50 for more
```

Rex keeps a pane open when its command fails. The output of a failed
command is also saved, so `beside --tail LABEL` still shows it after you
close the pane. Turn status reporting off with `setup{ status = false }`.

### Close, check

```sh
beside --close tests        # close the pane labelled tests
beside --close              # close every pane rex-beside opened in this tab
beside --doctor             # check the setup and show what it would use
beside --version
```

`--doctor` checks that you are in a Rex pane, that the module is loaded and
matches the command's version, which Markdown viewer and editor it would use, and
whether the agent skill is installed.

### Actions

rex-beside's actions are grouped under "Beside" in the command palette. Run
from the palette or a key, they ask for what they need:

| Action            | In the palette                                                                |
| ----------------- | ----------------------------------------------------------------------------- |
| `beside_run`      | Run Command Beside…: asks for a command and runs it beside you.               |
| `beside_markdown` | Show Markdown Beside…: picks a Markdown file in this repository.              |
| `beside_status`   | Side Panes…: lists the side panes with their state; focus, zoom or close one. |
| `beside_arrange`  | Arrange Side Panes…: picks a layout, marking the current one.                 |
| `beside_close`    | Close Side Panes: closes every side pane in this tab.                         |
| `beside_info`     | Reports the version, settings and Markdown viewer.                            |

The `beside` command calls the same actions with arguments, as do
`rex do beside_run label=tests argv='["npm","test"]'` and scripts.

The Markdown actions run `git` and the viewer lookup where Rex runs, so from
the palette they don't work yet in a pane on a remote host. Run `beside`
on that host instead.

## Configuration

```lua
require("rex-beside").setup{
  ratio = 45,                -- size of the first side pane, in percent
  layout = "auto",           -- auto, column, row, mixed or split
  status = true,             -- report command panes' state to Rex
  place = "right",           -- where it goes: right, below, left or above
  markdown_viewer = nil,     -- see below; nil picks one for you
  editor = nil,              -- e.g. { "nvim" }; nil uses $VISUAL, $EDITOR, nvim, vi
  keys = {                   -- none are bound unless you set them
    pick_markdown = "ctrl+cmd+m",
    close_side_panes = nil,
    arrange = nil,           -- re-pick the layout, e.g. after a resize
  },
}
```

With Amber, put the same table in `opts`. An unknown or invalid option is
logged as a warning and the default is used, so a typo never stops the rest
of `init.lua` from loading.

## Markdown viewers

Without `markdown_viewer`, rex-beside uses the first of these it finds:

1. `leaf -w` (live reload)
2. `glow -t` (live reload since glow 2.1)
3. `bat --paging=always -l md`
4. `less`

On Homebrew, `leaf` is the `leaf-markdown-viewer` package. `brew install
leaf` installs an unrelated tool.

To use another viewer, give its command. `{file}` marks where the path goes;
without it the path goes last.

```lua
markdown_viewer = { "mdcat", "--paginate", "{file}" }
```

Other terminal viewers that work: `mdfried`, `mdt` (md-tui), `frogmouth`,
`mdless`.

For one call, use `beside -v 'COMMAND' FILE.md`. For every call from a shell, set
`REX_BESIDE_MARKDOWN_VIEWER`. A per-call choice beats the environment, which
beats `setup{}`.

### Follow light and dark mode

A viewer picks its own colors. glow detects the terminal's background. leaf
would use its dark `ocean` theme even in light mode, so when rex-beside
picks leaf itself and you haven't chosen a leaf theme (no `LEAF_THEME` and
no `theme =` in leaf's `config.toml`), it starts leaf in `arctic` in light
mode and `ocean` in dark mode. It reads the appearance when the pane opens:
macOS's light or dark setting, or GNOME's color scheme on Linux.
`beside --doctor` shows when this applies.

To follow light and dark mode with your own leaf themes instead, choose the
theme when the pane opens:

```lua
require("rex-beside").setup{
  markdown_viewer = {
    "/bin/sh", "-c",
    'theme=my-light; '
      .. '[ "$(/usr/bin/defaults read -g AppleInterfaceStyle 2>/dev/null)" = Dark ] && theme=my-dark; '
      .. 'LEAF_THEME=$theme exec /opt/homebrew/bin/leaf -w "$1"',
    "leaf", "{file}",
  },
}
```

`my-light` and `my-dark` are files in `~/.config/leaf/themes`.

### Use a desktop app instead

```lua
markdown_viewer = { app = "Marked 2" }   -- app = true uses your default .md app
```

Or `beside --app Typora FILE.md`, or `REX_BESIDE_MARKDOWN_APP`. No pane
opens; the app does. Whether it reloads on save is up to the app. The app
opens on the machine running the Rex server, so rex-beside refuses when no Rex
window is connected on that machine.

## Your themes and settings

rex-beside sets no colors and no fonts of its own:

- Side panes are ordinary Rex terminals, so they use your Rex theme, font,
  line height and Improve Text Contrast setting.
- Commands run with your login shell's environment and draw their own
  colors, exactly as they would anywhere else.
- Markdown opens in the viewer you choose, with that viewer's own config
  and theme.
- Status reports carry only a state and a message; Rex decides how its tab
  and session indicators look.
- `beside --status`, `--doctor` and the palette lists are plain text and
  Rex's own palette.

So a theme change in Rex, your shell or your viewer applies to rex-beside's
panes too, with nothing to change here.

## For agents

The `rex-beside` skill tells an agent to check that it runs inside Rex
and to use one label per purpose (`devserver`, `tests`, `logs`). It leaves
your viewer choice alone and doesn't open panes for output only the agent
needs to read. Read it in [skills/rex-beside/SKILL.md](skills/rex-beside/SKILL.md).

## Development

```sh
brew install stylua lua-language-server shellcheck prettier jq
make hooks   # lint before each commit
make fmt     # format Lua, Markdown and JSON
make lint    # StyLua, lua-language-server, shellcheck, Prettier
make test    # all tests
```

`make test` needs a running local Rex server. The tests create and remove
their own sessions. CI runs the lint and `make test-offline`, the installer
tests, which need no Rex. `types/rex.lua` describes the Rex Lua API for the
language server.

## Licence

MIT. See [LICENSE](LICENSE).
