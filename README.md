# rex-beside

[![CI](https://github.com/olujicz/rex-beside/actions/workflows/ci.yml/badge.svg)](https://github.com/olujicz/rex-beside/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/olujicz/rex-beside)](https://github.com/olujicz/rex-beside/releases/latest)
[![License: MIT](https://img.shields.io/github/license/olujicz/rex-beside)](LICENSE)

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
- **`beside FILE.md`** shows Markdown beside you in your terminal viewer.
  With leaf or glow it reloads as the file changes.
- **An agent skill** teaches Claude Code and Codex when to use it.

Other Rex Markdown projects such as rex-md-viewer and mddog render Markdown
themselves. rex-beside doesn't: it runs any command in a pane, uses the viewer
you already have, and comes with a skill for agents.

**Contents:** [Quick start](#quick-start) · [Demo](#demo) ·
[Install](#install) · [Usage](#usage) · [Configuration](#configuration) ·
[Review tools](#review-tools) · [The agent skill](#what-the-agent-skill-does) ·
[Development](#development)

## Quick start

In a Rex pane:

```sh
git clone https://github.com/olujicz/rex-beside ~/.local/share/rex-beside
~/.local/share/rex-beside/install.sh
```

Add `require("rex-beside").setup{}` to your `init.lua` and run
`rex config reload`. Then try it:

```sh
beside --doctor               # check the setup
beside tests -w -- npm test   # run the tests beside you and wait for the result
beside PLAN.md                # show a Markdown file beside you
```

To install with Amber or add the agent skill, see [Install](#install).

## Demo

From a Rex pane in a clone of this repository:

```sh
demo/run.sh           # pauses a few seconds between steps
demo/run.sh --step    # waits for Enter before each step
```

It plays a coding agent working on a small project, with panes beside you:

- a live plan
- a dev server and a log tail
- a test run that fails, then a fix and a passing rerun in the same pane
- a deploy that turns out slow and moves to a pane
- a watcher that waits until the change is live
- a pane refused because rex-beside didn't open it
- a summary piped into the Markdown pane

It runs on a copy of `demo/project` and closes its panes when it ends.
`--keep` leaves them open.

## Requirements

- Rex 0.1.0-preview.25 or later. Rex is a preview, so its API may change.
- macOS or Linux, POSIX `sh`.
- A terminal Markdown viewer for showing Markdown (see
  [Markdown viewers](#markdown-viewers)).
- Optional: [tuicr](https://tuicr.dev/) for `beside --review`, and `jq` for
  `install.sh --skills` to add the agent hook.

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

`install.sh` symlinks the `rex-beside` module folder next to your `init.lua`
and the `beside` command into `~/.local/bin`. It doesn't edit `init.lua`.
Add this line yourself, then run `rex config reload`:

```lua
require("rex-beside").setup{}
```

`install.sh --uninstall` removes the links. `--prefix DIR` and
`--config-dir DIR` change where they go. `--skills` also links the agent
skill and adds its hook (see below).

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

Both plugins also bring a hook (`hooks/hooks.json`) that runs at the start
of each session. In a Rex pane it tells the agent to use beside on its own,
without waiting to be asked, and lists the
[agent features](#agent-features) you turned off. Outside Rex it prints
nothing. Codex asks you to trust a new hook once before it runs it.

#### Without a plugin marketplace

If plugin marketplaces are blocked where you work, run
`install.sh --skills`. For each agent you have installed, it:

- links the skill into `~/.claude/skills` (Claude Code) or
  `~/.agents/skills` (Codex)
- adds the session-start hook to `~/.claude/settings.json` (Claude Code) or
  `~/.codex/hooks.json` (Codex), once, and leaves the rest of the file as it
  is

`--uninstall` takes the hook out again. Adding the hook needs `jq`. Without
it, or when a file isn't valid JSON, the installer says so and you add the
hook yourself. It has the same form in either file; use the path to your
checkout:

```json
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "~/src/rex-beside/hooks/session-start.sh"
          }
        ]
      }
    ]
  }
}
```

Any other agent that reads Agent Skills can use
`npx skills add olujicz/rex-beside --skill rex-beside`.

## Usage

With `--`, rex-beside runs a command. Without it, rex-beside shows Markdown.

### Run a command

```sh
beside devserver -- npm run dev
beside logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
beside report -k -- git log --oneline -20
beside tests -w -- npm test
beside deploy -- env AWS_PROFILE=prod make deploy
```

| Option | Meaning                                                                                                          |
| ------ | ---------------------------------------------------------------------------------------------------------------- |
| `-p`   | Where the pane goes: `right` or `below` (see [Where panes go](#where-panes-go)).                                 |
| `-k`   | Keep the pane open after the command exits.                                                                      |
| `-w`   | Wait for the command to exit, print what the pane shows and exit with the command's status. The pane stays open. |

Without `-w` it prints the new pane's block ID and returns straight away.
`-w` suits one-shot commands such as a test run, where you want to watch the
run and the caller needs the result.

The command runs in the folder you call from. It gets your `PATH`, but its
other environment variables come from Rex, so put any others you need in the
command, as with `env` above.

Outside Rex the command runs in the current terminal. `-w` works there;
`--timeout` doesn't. Everything else rex-beside does needs Rex.

rex-beside only replaces panes it opened. If a pane you labelled yourself has
the same label, it refuses and asks for another label. It also won't replace
a pane whose command is still running, since that would stop it halfway.
Wait for it, close it with `beside --close LABEL`, or pass `--force` to stop
it and start the new command, as when you restart a dev server.

### Slow commands

When you don't know how long a command takes, give `-w` a time limit. If the
command finishes in time, you get its output and exit status. If not, beside
says so on stderr and exits 75 ("still running"). The command keeps going in
its pane, and `--wait` collects it later.

```sh
beside -w --timeout 30s build -- make all   # fast: output and status; slow: exit 75
beside --wait build                         # later: its output, exit with its status
beside --wait build --timeout 5m            # give up after 5 minutes: exit 75
beside -k build -- make all                 # start it and return at once; --wait later
```

| Option          | Meaning                                                                             |
| --------------- | ----------------------------------------------------------------------------------- |
| `--timeout DUR` | With `-w` or `--wait`: give up after `DUR` (`30`, `30s`, `5m` or `1h`) and exit 75. |
| `--wait LABEL`  | Wait for the command in the pane labelled `LABEL`, as `-w` does.                    |

`--wait` reads the pane, so the pane must still be open. Start the command
with `-k` or `-w`; a pane whose command fails stays open anyway. You can
`--wait` as often as you like. Closing the pane stops the command.

### Watch until done

`--watch` polls a status command and shows its latest output in a pane until
the work has settled. It prints the block ID and exits 0 at once; with `-w`
it waits and exits with the result. `beside --wait LABEL` collects it later.

```sh
beside deploy --watch --until "grep -q 'ready'" -- kubectl get pods
beside deploy --watch --every 10s --timeout 1h --fail "grep -q Failed" -w -- make status
```

| Option          | Meaning                                                                          |
| --------------- | -------------------------------------------------------------------------------- |
| `--watch`       | Run the command after `--` again and again.                                      |
| `--every DUR`   | The pause between rounds, at least `1s`. Default `5s`.                           |
| `--timeout DUR` | Give up after `DUR`, even in a round that hangs, and exit 124. Default `30m`.    |
| `--until CHECK` | An `sh` command that reads the round's output on stdin; exit 0 when it succeeds. |
| `--fail CHECK`  | The same, but a success means failure: exit 1.                                   |
| `-w`            | Wait, then print the last output and a closing line.                             |

Without `--until`, a round that exits 0 ends the watch. Ctrl+C in the pane
stops it (exit 130). The pane stays open, so `-k` isn't needed.

### Work together in a shared shell

For a deploy or a production change you may want your own hands on the
commands, with an agent beside you as a second pair of eyes. `--cowork`
opens a shared shell on the left of your pane: your normal login shell, one
per tab. You type and press Enter there. The agent types suggestions at your
prompt without running them, follows what happens and comments in chat.

```sh
beside --cowork                         # open it, or get the tab's one: block ID
beside --suggest 'kubectl get pods'     # type it at your prompt; you press Enter
beside --next --timeout 90s             # wait for what happens next and print it
```

`--suggest` never sends Enter. It types only when the shell is at its prompt
reading keys and the line looks empty:

- the text before the cursor ends in a prompt character
- nothing of yours is under the cursor
- you aren't typing a redirect, and it isn't a `> ` continuation prompt

Otherwise it refuses with exit 3 and says why. That includes while a
command, `read` or an `ssh` session runs there, and text that has a newline.
The agent then gives the command in chat. `--suggest` sends a bracketed paste
when your shell asks for one. It exits 4 when the line doesn't show the text
as sent, so check the line before you press Enter.

`--next` prints a header and the new output, at most the last 200 lines. The
header says what happened:

| Header                         | When                                                                                       |
| ------------------------------ | ------------------------------------------------------------------------------------------ |
| `finished (exit unknown)`      | The shell is back at its prompt. Several commands come together if all finished meanwhile. |
| `still running: PROGRAM`       | A running program's output has been still for 3 seconds.                                   |
| `full-screen program: PROGRAM` | An editor or pager holds the screen.                                                       |

Its first look after opening only notes what is there. `--timeout` exits 75
when nothing new happened. Exit codes aren't visible from outside the shell,
so the agent judges success from the output.

A command never replaces the shared shell, and a bare `--close` leaves it.
Close it with `beside --close cowork`, or type `exit` in it.

### Where panes go

A tab has up to two places for side panes: a column on the right and a row
below your pane. `-p right` or `-p below` picks one. It works for commands,
Markdown (`beside -p right PLAN.md`) and `--edit`.

```sh
beside -p right PLAN.md                      # the document: full height
beside -p below devserver -- npm run dev     # output: a row under you
beside logs -- tail -f log/development.log   # joins the row below
```

Without `-p`:

- a pane with a label that is already open stays in its place
- any other pane goes where the tab's last one went
- the tab's first pane goes by your pane's shape on screen: on the right when
  your pane is at least half again as wide as it is tall, otherwise below

The shape is measured in pixels (from Rex's cell size), not characters. So
the same layout comes out on a laptop, a 4K or a portrait monitor, at any
scale or font size.

The first pane in a place takes a share of your pane (`ratio`, 45% by
default). Later ones share that space evenly, and your pane keeps its size.
Replacing a pane keeps it in its place unless `-p` moves it. Closing one
evens out the rest.

The column on the right is full height only when it comes first. Opened
after the row below, it is as tall as your pane.

rex-beside keeps new panes readable. A pane that would get fewer than 30
columns or 6 rows where you asked (or where the default puts it) goes in the
other place, if that one has room. `beside` then prints a note on stderr,
such as `beside: not enough room on the right; opened tests below`. If
neither place has room, the pane goes where you asked. Replacing a pane in
its place never moves it.

### Show Markdown

```sh
beside PLAN.md              # created if it doesn't exist yet
git log -5 | beside         # piped Markdown
```

There's one Markdown pane per tab, labelled `markdown`. A second file
replaces the first. Piped Markdown goes to one temporary file per pane, so
piping again updates the same pane. Files left for a day are removed.

### Edit files

```sh
beside --edit src/app.ts:42            # the file at line 42
beside --edit app.ts:42:7 README.md    # several files; LINE:COL too
beside --edit --no-focus config.toml   # open it, but keep focus here
```

`FILE:LINE` and `FILE:LINE:COL` work as in compiler output and stack traces.
A file whose name contains `:` opens as named. Focus moves to the editor
unless you pass `--no-focus`.

The editor is `$VISUAL`, else `$EDITOR`, else `nvim` if installed, else
`vi`. It opens in one pane per tab, labelled `editor`. Neovim listens on a
socket, so later files open in the same Neovim at their line, with `:drop`.
Files you already have open there stay open, unsaved changes included. Any
other editor can't be reached once it runs, so `beside --edit` refuses while
its pane is open.

A bare `beside --close` leaves editor panes alone. `beside --close editor`
refuses while Neovim has unsaved changes or doesn't answer. For any other
editor it always refuses, since rex-beside can't check it: quit the editor in
its pane.

### Review changes

```sh
beside --review -w                       # review uncommitted changes, then print the comments
beside --review -w --commits main..HEAD  # review commits instead
beside --review-comments                 # the comments so far, without waiting
```

`beside --review` opens your review tool on the repository's changes in a
pane labelled `review` beside you, and moves focus there (`--no-focus`
keeps it here). You read the diff and comment on lines. With `-w`, beside
waits until you close the review and prints your comments:

```
Reviewed 2 of 3 files, 2 comments.

(review)
Looks good otherwise.

src/app.ts:42 (new)
Handle the empty list here.
```

The first line counts the files you marked reviewed and the comments, so an
agent can tell "approved" from "closed without looking"
(`Nothing reviewed: ...`). `--json` prints the same as a JSON object.

Only comments from this review are printed. tuicr keeps one session per
change, so `--all` adds the ones from earlier reviews of it.

With `-w --timeout DUR`, beside gives up after DUR if the review is still
open, and exits 75. `beside --review-comments -w` then waits for the same
review. `--review-comments` reads the review beside last opened for this
repository in this Rex session.

`--staged` reviews only staged changes, where the tool can (tuicr can't).
The tool is tuicr unless you set `review_tool` (see
[Review tools](#review-tools)).

### Status

Command panes report their state to Rex with the
[Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status).
A pane is working while its command runs, then done ("Finished in 12s"),
error ("Exit 2 after 41s"), or idle when you stop it. Rex shows the state in
its tab and session indicators. Tools that read program status, such as
dashboards, pick it up too.

```sh
beside --status                          # label, state, block ID, detail
rex capture -b BLOCK-ID --trim --unwrap  # a pane's text
```

Use the block ID with `rex capture`: labels are only unique within a tab.
Rex keeps a pane open when its command fails, so you can read it.

### Close panes and check the setup

```sh
beside --close tests        # close the pane labelled tests, even while it runs
beside --close              # close rex-beside's panes here, except running commands
beside --close --force      # those too
beside --features           # what agents use beside for on their own
beside --doctor             # check the setup and show what it would use
beside --version
```

`--doctor` checks that you're in a Rex pane, and that the module is loaded
and matches the command's version. It also shows:

- which Markdown viewer and editor it would use
- which [agent features](#agent-features) are off
- whether it finds the agent skill, in your skills folders or a plugin
  install

### Other agents

```sh
beside --agents
```

```
claude    working  morning-dune    ~/Projects/app      feature/x  SAME CHECKOUT
codex     idle     restless-ridge  ~/Projects/api      main
claude    blocked  morning-marsh   ~/Projects/app-fix  fix/y      same repo, own worktree
```

This lists the other coding agents running in Rex (`claude`, `codex`,
`opencode`, `pi`, `gemini`, `aider`) with their state, session, folder and
branch. The folder is where each agent was started. `SAME CHECKOUT` marks an
agent working in your git checkout, where switching branches or committing
would get in its way. `beside --agents` only reads; it changes nothing.

The skill tells agents to check before editing, and to use their own
worktree when they share a checkout. After the merge they remove their
worktree and merged branch, without forcing either.

### Actions

rex-beside's actions are grouped under "Beside" in the command palette. Run
from the palette or a key, every action but `beside_info` asks for what it
needs. The file pickers list the most recently changed files first, with how
long ago each changed.

| Action            | In the palette                                                                                                         |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------- |
| `beside_run`      | Run Command Beside…: asks for a command and runs it beside you.                                                        |
| `beside_markdown` | Show Markdown Beside…: picks a Markdown file in this repository.                                                       |
| `beside_edit`     | Edit File Beside…: picks a file in this repository and opens it in your editor.                                        |
| `beside_review`   | Review Changes Beside…: asks what to review (uncommitted, staged if your tool can, this branch against main).          |
| `beside_status`   | Side Panes…: lists the side panes with their state; focuses, zooms or closes one.                                      |
| `beside_close`    | Close Side Panes…: closes the finished panes, all of them (running ones too), or the one you pick; never editors.      |
| `beside_cowork`   | Cowork Shell: opens the shared shell on the left and moves focus to it.                                                |
| `beside_agents`   | Other Agents…: lists the other agents, where they work and whether they share your checkout; focuses the one you pick. |
| `beside_info`     | Reports the version, Markdown viewer and editor.                                                                       |

The `beside` command calls the same actions with arguments, as do
`rex do beside_run label=tests argv='["npm","test"]'` and scripts. To put
one on a key, use `rex.bind` in your `init.lua`, for example
`rex.bind("ctrl+cmd+m", "beside_markdown")`.

The Markdown and editor actions run `git` and look up programs on the
machine Rex runs on. So they don't work yet for a pane on a remote host; run
`beside` on that host instead.

## Configuration

```lua
require("rex-beside").setup{
  ratio = 45,              -- size of a new column or row, in percent (1-99)
  markdown_viewer = nil,   -- see below; nil picks one for you
  review_tool = nil,       -- "tuicr" or a table; see Review tools
  agent = {},              -- features agents use on their own; see Agent features
}
```

With Amber, put the same table in `opts`. An unknown or invalid option logs
a warning and falls back to the default, so a typo never stops the rest of
`init.lua` from loading.

### A full example

An `init.lua` that sets every option and puts the palette actions on keys:

```lua
require("rex-beside").setup{
  -- New side panes take 40% of the column or row they split.
  ratio = 40,
  -- Use glow with a fixed width instead of the first viewer found.
  markdown_viewer = { "glow", "-p", "-w", "100", "{file}" },
  -- Review with tuicr even if another review tool is added later.
  review_tool = "tuicr",
  -- Agents run slow work in their own shell instead of a pane.
  agent = { slow_work = false },
}

rex.bind("ctrl+cmd+r", "beside_run")      -- asks for a command, runs it beside you
rex.bind("ctrl+cmd+m", "beside_markdown") -- picks a Markdown file in this repository
rex.bind("ctrl+cmd+e", "beside_edit")     -- picks a file and opens it in your editor
rex.bind("ctrl+cmd+v", "beside_review")   -- asks what to review, opens it beside you
rex.bind("ctrl+cmd+s", "beside_status")   -- lists side panes; focus, zoom or close one
rex.bind("ctrl+cmd+w", "beside_close")    -- asks which side panes to close, keeps editors
```

The same with Amber. The options go in `opts`, and the `rex.bind` lines stay
in `init.lua`:

```lua
amber.setup({
  plugins = {
    {
      "olujicz/rex-beside",
      version = "^0.1.0",
      opts = {
        ratio = 40,
        markdown_viewer = { "glow", "-p", "-w", "100", "{file}" },
        review_tool = "tuicr",
      },
      build = "./install.sh --bin-only",
    },
  },
})
```

The editor isn't a `setup{}` option: `beside --edit` uses `$VISUAL`, then
`$EDITOR`, then `nvim`, then `vi` (see [Edit files](#edit-files)). Run
`beside --doctor` after a `rex config reload` to see the ratio, viewer,
editor and review tool it picked up.

## Markdown viewers

Without `markdown_viewer`, rex-beside uses the first of these it finds on
your `PATH`:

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
`mdless`. To pick a theme by light or dark mode, run the viewer through
`sh -c` and choose the theme there.

## Review tools

`beside --review` uses [tuicr](https://tuicr.dev/)
(`brew install tuicr`). Set `review_tool = "tuicr"` to name it, or describe
another tool with two commands:

```lua
review_tool = {
  name = "mytool",                              -- optional; defaults to the program's name
  open = { "mytool", "{scope}" },               -- runs in the review pane
  scopes = {                                    -- what replaces {scope}, per kind of review
    worktree = { "--uncommitted" },
    commits = { "--range", "{revset}" },
    -- staged = { ... } if the tool can review only staged changes
  },
  comments = { "mytool-comments", "{repo}" },   -- runs after the review closes
}
```

`open` runs in the repository root. If `scopes` lacks the kind of review
asked for, beside refuses and names the tool. `comments` also runs in the
root, after the review closes, with `{repo}` replaced by the root. It prints
the comments as JSON on stdout:

```json
{
  "status": "ok",
  "reviewed_files": 2,
  "files": 3,
  "comments": [
    {
      "path": "src/app.ts",
      "start_line": 42,
      "end_line": 42,
      "side": "new",
      "type": "issue",
      "body": "Handle the empty list here."
    },
    { "path": "README.md", "body": "A file comment." },
    { "body": "A comment on the whole review." }
  ]
}
```

`status` is `ok`, or `nothing_reviewed` when the user closed the review
without doing anything. `reviewed_files` and `files` may be `null`, and a
comment needs only `body`.

If `comments` exits non-zero or prints anything but this object, the
comments couldn't be read. `beside` says so with the tool's stderr and
exits 1. `beside --review --json` prints the same shape.

## What the agent skill does

The `rex-beside` skill tells an agent to:

- check that it runs inside Rex
- show what you should look at (a diff, a plan, a report, a file) beside you
  instead of in chat
- leave out the [features](#agent-features) you turned off
- use one label per purpose (`devserver`, `tests`, `logs`)
- arrange the tab for the work: documents and the editor in the column on
  the right; logs, servers and test runs in the row below

It leaves your viewer choice alone and doesn't open panes for output only
the agent needs to read.

It also teaches the agent to notice when something it starts will take a
while: an infrastructure change, a deploy, a build, a long test suite, a
migration or a CI run. The agent then gives you a pane that shows the
progress: `-w --timeout` for a slow command, `--watch` for a change that
takes effect after the command returns. It waits for the real end state (a
finished rollout, a synced app, a record with the new value). It collects
the result without running past its own time limits and tells you how it
ended. It closes the panes of work that succeeded and leaves failed ones
open.

[skills/rex-beside/slow-work.md](skills/rex-beside/slow-work.md) has recipes
for Terraform, Kubernetes, CI, long test suites and dev servers, plus the
pattern for anything else and what to watch out for. The skill itself is
[skills/rex-beside/SKILL.md](skills/rex-beside/SKILL.md).

## Agent features

Agents use beside on their own, without you asking. Each thing they use it
for is a feature you can turn off in `setup{}`:

```lua
agent = {
  changes = true,    -- show their changes and diffs with --review
  plans = true,      -- plans and reports they write in the Markdown pane
  output = true,     -- dev servers, tests and logs in a pane to watch
  slow_work = true,  -- a pane for work that takes a while (-w --timeout, --watch)
  cowork = true,     -- work with you in a shared shell for deploys and production changes
  files = true,      -- open files for you with --edit
  agents = true,     -- check for other agents before editing; clean up worktrees
}
```

All are on unless you set one to `false`. With a feature off, an agent does
what it would without rex-beside, and uses that feature only when you ask
for a pane. Your own `beside` commands keep every feature.

`beside --features` lists them. Agents read that list, which the
session-start hook hands them.

## Your themes and settings

rex-beside sets no colors and no fonts of its own:

- Side panes are ordinary Rex terminals, so they use your Rex theme, font,
  line height and Improve Text Contrast setting.
- Commands run with your `PATH` and Rex's other environment variables, and
  draw their own colors, exactly as they would anywhere else.
- Markdown opens in the viewer you choose, with that viewer's own config
  and theme.
- Status reports carry only a state and a message; Rex decides how its tab
  and session indicators look.
- `beside --status`, `--doctor` and the palette lists are plain text and
  Rex's own palette.

So a theme change in Rex, your shell or your viewer applies to rex-beside's
panes too, with nothing to change here.

## Development

```sh
brew install stylua lua-language-server shellcheck prettier jq
make hooks   # lint before each commit
make fmt     # format Lua, Markdown and JSON
make lint    # StyLua, lua-language-server, shellcheck, Prettier
make test    # all tests
```

`make test` needs a running local Rex server; the tests create and remove
their own sessions. CI runs the lint and `make test-offline`, which covers
the unit tests and the tests that need no Rex. `types/rex.lua` describes the
Rex Lua API for the language server.

[CONTRIBUTING.md](CONTRIBUTING.md) covers setup, checks and releases.
[docs/architecture.md](docs/architecture.md) explains how the parts fit
together.

## Licence

MIT. See [LICENSE](LICENSE).
