# rex-pane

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
│  (you keep typing here)  │  rex-pane devserver │
└──────────────────────────┴─────────────────────┘
```

It is built for coding agents. An agent can put a dev server, a test watcher
or the plan it is writing beside itself. You watch while it keeps working.
It works just as well by hand.

- **`rex-pane LABEL -- CMD`** runs a command beside you. Running it again
  with the same label replaces that pane instead of adding another.
- **`rex-pane FILE.md`** shows Markdown beside you in your terminal viewer,
  live-reloading as the file changes.
- **An agent skill** teaches Claude Code and Codex when to use it.

Other Rex Markdown projects such as rex-md-viewer and mddog render Markdown
themselves. rex-pane doesn't: it runs any command in a pane, uses the viewer
you already have, and comes with a skill for agents.

## Demo

From a Rex pane in a clone of this repository:

```sh
demo/run.sh           # pauses a few seconds between steps
demo/run.sh --step    # waits for Enter before each step
```

It works like a coding agent on a small project, in panes beside you: a
live plan, a dev server and a log tail, a test run that fails, a fix and a
passing rerun in the same pane, a pane refused because rex-pane didn't open
it, and a summary piped into the Markdown pane. It runs on a copy of
`demo/project` and closes its panes when it ends; `--keep` leaves them open.

## Requirements

- Rex 0.1.0-preview.25 or later. Rex is a preview, so its API may change.
- macOS or Linux, POSIX `sh`.
- A terminal Markdown viewer for showing Markdown (see [Markdown viewers](#markdown-viewers)).

## Install

### With Amber

[Amber](https://github.com/rawnly/amber) is a plugin manager for Rex. Add
rex-pane to your plugin list:

```lua
amber.setup({
  plugins = {
    { "olujicz/rex-pane", version = "^0.1.0", opts = {}, build = "./install.sh --bin-only" },
  },
})
```

Then run `amber install`. The build step links `rex-pane` into
`~/.local/bin`. `version` follows the release tags (`vX.Y.Z`); leave it out
to track the main branch. See [CHANGELOG.md](CHANGELOG.md).

### By hand

```sh
git clone https://github.com/olujicz/rex-pane ~/.local/share/rex-pane
~/.local/share/rex-pane/install.sh
```

`install.sh` symlinks `rex-pane.lua` next to your `init.lua` and the
`rex-pane` command into `~/.local/bin`. It doesn't edit `init.lua`. Add this line
yourself, then run `rex config reload`:

```lua
require("rex-pane").setup{}
```

`install.sh --uninstall` removes the links. `--prefix DIR` and
`--config-dir DIR` change where they go.

### The agent skill

Claude Code:

```
/plugin marketplace add olujicz/rex-pane
/plugin install rex-pane@rex-pane
```

Codex:

```sh
codex plugin marketplace add olujicz/rex-pane
codex plugin add rex-pane@rex-pane
```

Start a new session afterwards so the agent loads the skill.

#### Without a marketplace

If plugin marketplaces are blocked where you work, `install-skills.sh` puts
the skill straight into the agents' skill folders: `~/.claude/skills` for
Claude Code and `~/.agents/skills` for Codex. By default it installs for
each agent whose folder (`~/.claude`, `~/.codex`) exists.

From a clone it links the skill, so `git pull` updates it:

```sh
~/.local/share/rex-pane/install-skills.sh
```

Without a clone it downloads the repository and copies the skill:

```sh
curl -fsSL https://raw.githubusercontent.com/olujicz/rex-pane/main/install-skills.sh | sh
```

| Option                         | Meaning                                                                                                          |
| ------------------------------ | ---------------------------------------------------------------------------------------------------------------- |
| `-l LAYOUT`                    | How side panes are arranged; see [Layouts](#layouts). Default `auto`, or `$REX_PANE_LAYOUT`.                     |
| `-p right\|below\|left\|above` | Where the first side pane goes. Default `right`.                                                                 |
| `-r PCT`                       | How much space the first side pane gets, in percent. Default 45, or `$REX_PANE_RATIO`.                           |
| `-k`                           | Keep the pane open after the command exits.                                                                      |
| `-w`                           | Wait for the command to exit, print what the pane shows and exit with the command's status. The pane stays open. |

Set `REX_PANE_TARBALL` to a `.tar.gz` URL or file to download from a
mirror. `install.sh --skills` runs `install-skills.sh` for you.

Any other agent that reads Agent Skills can use
`npx skills add olujicz/rex-pane --skill rex-side-panes`.

## Usage

With `--`, rex-pane runs a command. Without it, rex-pane shows Markdown.

### Run a command

```sh
rex-pane devserver -- npm run dev
rex-pane tests -p below -r 30 -- cargo watch -x test
rex-pane logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
rex-pane report -k -- git log --oneline -20
rex-pane tests -w -- npm test
```

| Option                         | Meaning                                                                                                          |
| ------------------------------ | ---------------------------------------------------------------------------------------------------------------- |
| `-p right\|below\|left\|above` | Where the pane goes. Default `right`.                                                                            |
| `-r PCT`                       | How much of the space it gets, in percent. Default 45, or `$REX_PANE_RATIO`.                                     |
| `-k`                           | Keep the pane open after the command exits.                                                                      |
| `-w`                           | Wait for the command to exit, print what the pane shows and exit with the command's status. The pane stays open. |

Without `-w` it prints the new pane's block ID and returns straight away.
`-w` suits one-shot commands, such as a test run, where you want to watch
the run and the caller needs the result. Outside Rex the command runs in the
current terminal.

rex-pane only replaces panes it opened. If a pane you labelled yourself has
the same label, it refuses and asks for another label.

### Layouts

rex-pane arranges its panes so yours keeps its size:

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
rex-pane --layout            # the setting, what auto picks here, this tab's layout
rex-pane --arrange mixed     # move this tab's panes into another layout
rex-pane --arrange           # pick the layout again, e.g. after resizing the window
```

`--arrange` moves the open panes without restarting what runs in them. The
agent skill reads `--layout`: when the setting is `auto`, an agent picks a
layout to suit its work (`mixed` for a plan beside commands, `row` for long
log lines) and re-arranges once when the work changes. A layout you set in
`setup{}` or `REX_PANE_LAYOUT` is never overridden.

### Show Markdown

```sh
rex-pane PLAN.md              # created if it doesn't exist yet
git log -5 | rex-pane         # piped Markdown
rex-pane -p below -r 30 PLAN.md
rex-pane -v 'glow -p' notes.md
```

There's one Markdown pane per tab, labelled `markdown`. A second file
replaces the first. Piped Markdown goes to one temporary file per pane, so
piping again updates the same pane, and files left for a day are removed.

### Close, check

```sh
rex-pane --close tests        # close the pane labelled tests
rex-pane --close              # close every pane rex-pane opened in this tab
rex-pane --doctor             # check the setup and show what it would use
rex-pane --version
```

`--doctor` checks that you are in a Rex pane, that the module is loaded and
matches the command's version, which Markdown viewer it would use, and
whether the agent skill is installed.

### Actions

rex-pane calls actions the module registers. They're grouped under "Side
Panes" in the command palette, and you can run them with `rex do`:

| Action                   | What it does                                                     |
| ------------------------ | ---------------------------------------------------------------- |
| `rex_pane_run`           | Runs a command beside the calling pane.                          |
| `rex_pane_markdown`      | Shows a Markdown file beside the calling pane.                   |
| `rex_pane_pick_markdown` | Picks a Markdown file in the current repository and shows it.    |
| `rex_pane_close`         | Closes the panes rex-pane opened in this tab, or one by `label`. |
| `rex_pane_arrange`       | Moves this tab's side panes into a `layout`, or re-picks it.     |
| `rex_pane_info`          | Reports the version, settings and Markdown viewer.               |

The Markdown actions run `git` and the viewer lookup where Rex runs, so from
the palette they don't work yet in a pane on a remote host. Run `rex-pane`
on that host instead.

## Configuration

```lua
require("rex-pane").setup{
  ratio = 45,                -- size of the first side pane, in percent
  layout = "auto",           -- auto, column, row, mixed or split
  place = "right",           -- where it goes: right, below, left or above
  markdown_viewer = nil,     -- see below; nil picks one for you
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

Without `markdown_viewer`, rex-pane uses the first of these it finds:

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

For one call, use `rex-pane -v 'COMMAND' FILE.md`. For every call from a shell, set
`REX_PANE_MARKDOWN_VIEWER`. A per-call choice beats the environment, which
beats `setup{}`.

### Use a desktop app instead

```lua
markdown_viewer = { app = "Marked 2" }   -- app = true uses your default .md app
```

Or `rex-pane --app Typora FILE.md`, or `REX_PANE_MARKDOWN_APP`. No pane
opens; the app does. Whether it reloads on save is up to the app. The app
opens on the machine running the Rex server, so rex-pane refuses when no Rex
window is connected on that machine.

## For agents

The `rex-side-panes` skill tells an agent to check that it runs inside Rex
and to use one label per purpose (`devserver`, `tests`, `logs`). It leaves
your viewer choice alone and doesn't open panes for output only the agent
needs to read. Read it in [skills/rex-side-panes/SKILL.md](skills/rex-side-panes/SKILL.md).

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
