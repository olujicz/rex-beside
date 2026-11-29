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
  live-reloading as the file changes with leaf or glow.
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
passing rerun in the same pane, a deploy that turns out slow and moves to a
pane, a watcher that waits until the change is live, a pane refused because
rex-beside didn't open it, and a summary piped into the Markdown pane. It runs on a copy of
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

If plugin marketplaces are blocked where you work, `install.sh --skills`
links the skill into `~/.claude/skills` for Claude Code and
`~/.agents/skills` for Codex, for each agent you have installed. Any other
agent that reads Agent Skills can use
`npx skills add olujicz/rex-beside --skill rex-beside`.

`install.sh --skills` also adds the session-start hook to
`~/.claude/settings.json` for Claude Code and `~/.codex/hooks.json` for
Codex, once, for each agent you have installed, and `--uninstall` takes it
out again; it leaves the rest of each file as it is. That needs `jq`.
Without it, or when a file isn't valid JSON, the installer says so and you
add the hook yourself, in the same form in either file, with the path to
your checkout:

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

## Usage

With `--`, rex-beside runs a command. Without it, rex-beside shows Markdown.

### Run a command

```sh
beside devserver -- npm run dev
beside logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
beside report -k -- git log --oneline -20
beside tests -w -- npm test
```

| Option | Meaning                                                                                                          |
| ------ | ---------------------------------------------------------------------------------------------------------------- |
| `-p`   | Where the pane goes: `right` or `below` (see [Where panes go](#where-panes-go)).                                 |
| `-k`   | Keep the pane open after the command exits.                                                                      |
| `-w`   | Wait for the command to exit, print what the pane shows and exit with the command's status. The pane stays open. |

Without `-w` it prints the new pane's block ID and returns straight away.
`-w` suits one-shot commands, such as a test run, where you want to watch
the run and the caller needs the result. Outside Rex the command runs in the
current terminal.

rex-beside only replaces panes it opened. If a pane you labelled yourself has
the same label, it refuses and asks for another label.

### Slow commands

When you don't know how long a command takes, `--after` runs it detached and
waits up to a time you give. If it finishes in time you get its output and
exit status, as if you had run it yourself. If not, it is followed in a pane
beside you, the block ID is printed and the exit status is 75 ("still
running"). The command keeps going whether or not the pane is open; closing
the pane or `beside --close` never stops it, only Ctrl+C in the pane does.

```sh
beside --after 30s build -- make all      # fast: output and status; slow: a pane, exit 75
beside --wait build                       # later: its output, exit with its status
beside --wait build --timeout 5m          # give up after 5 minutes: exit 75
beside --after 10s tests -w -- npm test   # keep waiting, then act as if it had finished
```

| Option          | Meaning                                                                                  |
| --------------- | ---------------------------------------------------------------------------------------- |
| `--after DUR`   | Wait up to `DUR` (`30`, `30s`, `5m` or `1h`) before following the command in a pane.     |
| `-w`            | With `--after`: keep waiting after the pane opens, then print the result and its status. |
| `--wait LABEL`  | Wait for what `LABEL` started (`--after` or `--watch`), print its output and status.     |
| `--timeout DUR` | With `--wait`: give up after `DUR`, say so on stderr and exit 75.                        |

The command's stdin is `/dev/null`, and its stdout and stderr come back
separately. A label whose command is still running can't be reused or closed:
wait for it first. `beside --status` lists it as `detached` when its pane is
closed. If the pane can't be opened, beside says so on stderr and waits for
the result instead, so its exit status is always the command's or 75. Outside
Rex `--after` just runs the command, and `--wait` fails.

The command runs in its own process group, so Ctrl+C in the pane reaches it
and a tool that stops your shell's process group doesn't stop it. That needs
`setsid -f` (util-linux, as on most Linux systems) or a shell with job
control such as macOS's `sh`. Without either (busybox, as on Alpine, or dash
when there's no terminal) the command stays in your process group: Ctrl+C in
the pane may not reach it, and whatever kills your shell's process group
kills it too.

### Watch until done

`--watch` polls a status command and shows its latest output in a pane until
the work has settled. It prints the block ID and exits 0 at once; with `-w`
it waits and exits with the result. `--wait LABEL` collects it later.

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
stops it (exit 130). `--watch` can't be combined with `--after` or `-k`.
Outside Rex it polls in the current terminal and prints the last round.

### Where panes go

A tab has up to two places for side panes: a column on the right and a row
below your pane. `-p right` or `-p below` picks one; it works for commands,
Markdown (`beside -p right PLAN.md`) and `--edit`.

```sh
beside -p right PLAN.md                      # the document: full height
beside -p below devserver -- npm run dev     # output: a row under you
beside logs -- tail -f log/development.log   # joins the row below
```

Without `-p`, a pane with a label that is already open stays in its place,
and any other goes where the tab's last one went. The tab's first
pane goes by your pane's shape on screen: on the right when it is at least
half again as wide as it is tall, otherwise below. The shape is measured in
pixels (from Rex's cell size), not characters, so the same pane layout comes
out on a laptop, a 4K or portrait monitor, at any scale or font size.

The first pane in a place takes a share of your pane (`ratio`, 45% by
default). Later ones share that space evenly and your pane keeps its size, replacing one keeps it in its
place (unless `-p` moves it), and closing one evens out the rest.

The column on the right is full height only when it comes first; opened
after the row below, it is as tall as your pane.

rex-beside keeps new panes readable. When a pane where you asked (or where
the default puts it) would get fewer than 30 columns or 6 rows, it goes in
the other place if that one has room, and `beside` prints a note such as `beside: not enough room
on the right; opened tests below` on stderr. If neither place has room, it
goes where you asked. Replacing a pane in its place never moves it.

### Show Markdown

```sh
beside PLAN.md              # created if it doesn't exist yet
git log -5 | beside         # piped Markdown
```

There's one Markdown pane per tab, labelled `markdown`. A second file
replaces the first. Piped Markdown goes to one temporary file per pane, so
piping again updates the same pane, and files left for a day are removed.
Outside Rex the Markdown opens in `$PAGER`.

### Edit files

```sh
beside --edit src/app.ts:42            # the file at line 42
beside --edit app.ts:42:7 README.md    # several files; LINE:COL too
beside --edit --no-focus config.toml   # open it, but keep focus here
```

`FILE:LINE` and `FILE:LINE:COL` work as in compiler output and stack
traces; a file whose name contains `:` opens as named. Focus moves to the
editor unless you pass `--no-focus`.

The editor is `$VISUAL`, else `$EDITOR`, else `nvim` if installed, else
`vi`. It opens in one pane per tab, labelled `editor`. Neovim listens on a
socket, so later files open in the same Neovim at their line, with `:drop`,
and files you have open there, with their unsaved changes, stay. Any other
editor can't be reached once it runs, so `beside --edit` refuses while its
pane is open. Outside Rex the editor runs in the current terminal.

A bare `beside --close` leaves editor panes alone. `beside --close editor`
refuses while Neovim has unsaved changes or doesn't answer, and always for
any other editor, since rex-beside can't check it: quit it in its pane.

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

The first line says how many files you marked reviewed and how many
comments there are, so an agent can tell "approved" from "closed without
looking" (`Nothing reviewed: ...`). `--json` prints the same as a JSON
object. Only comments from this review are printed; tuicr keeps one session
per change, so `--all` adds the ones from earlier reviews of it.

`-w --timeout DUR` gives up after DUR while the review is still open and
exits 75; `beside --review-comments -w` then waits for the same review.
`--review-comments` reads the review beside last opened for this
repository in this Rex session. `--staged` reviews only staged changes,
where the tool can (tuicr can't). The tool is tuicr unless you set
`review_tool` (see [Review tools](#review-tools)). Outside Rex,
`beside --review` runs tuicr in the current terminal; read the comments
there.

### Status

Command panes tell Rex what they are doing, with the
[Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status):
working while the command runs, then done ("Finished in 12s"), error ("Exit
2 after 41s") or idle when you stop it. Rex shows it in its tab and session
indicators, and tools that read program status, such as dashboards, pick it
up too.

```sh
beside --status                          # label, state, block ID, detail
rex capture -b BLOCK-ID --trim --unwrap  # a pane's text
```

Use the block ID with `rex capture`: labels are only unique within a tab.
Rex keeps a pane open when its command fails, so you can read it. A command
started with `--after` whose pane you closed shows as `detached` while it
runs, then as `done` or `error` until you collect it with `beside --wait`.

### Close, check

```sh
beside --close tests        # close the pane labelled tests
beside --close              # close every pane rex-beside opened in this tab
beside --features           # what agents use beside for on their own
beside --doctor             # check the setup and show what it would use
beside --version
```

`--doctor` checks that you are in a Rex pane, that the module is loaded and
matches the command's version, which Markdown viewer and editor it would use,
which [agent features](#agent-features) are off, and whether it finds the agent skill (in your skills folders or a plugin
install).

### Other agents

```sh
beside --agents
```

```
claude    working  morning-dune    ~/Projects/app      feature/x  SAME CHECKOUT
codex     idle     restless-ridge  ~/Projects/api      main
claude    blocked  morning-marsh   ~/Projects/app-fix  fix/y      same repo, own worktree
```

Lists the other coding agents running in Rex (`claude`, `codex`, `opencode`,
`pi`, `gemini`, `aider`) with their state, session, folder and branch.
The folder is where each agent was started. `SAME CHECKOUT` marks one
working in your git checkout, where switching
branches or committing would get in its way. The skill tells agents to check
before editing, to use their own worktree then, and to remove their worktree
and merged branch after the merge, without forcing either. It only reads;
nothing is changed.

### Actions

rex-beside's actions are grouped under "Beside" in the command palette. Run
from the palette or a key, `beside_run`, `beside_markdown` and
`beside_status` ask for what they need; `beside_edit` needs files, so use
`beside --edit`:

| Action            | In the palette                                                        |
| ----------------- | --------------------------------------------------------------------- |
| `beside_run`      | Run Command Beside…: asks for a command and runs it beside you.       |
| `beside_markdown` | Show Markdown Beside…: picks a Markdown file in this repository.      |
| `beside_edit`     | Opens files in your editor beside you (from `beside --edit`).         |
| `beside_review`   | Review Changes Beside: opens your review tool on uncommitted changes. |
| `beside_status`   | Side Panes…: lists the side panes with their state; focuses one.      |
| `beside_close`    | Close Side Panes: closes every side pane in this tab except editors.  |
| `beside_info`     | Reports the version, Markdown viewer and editor.                      |

The `beside` command calls the same actions with arguments, as do
`rex do beside_run label=tests argv='["npm","test"]'` and scripts. To put
one on a key, use `rex.bind` in your `init.lua`, for example
`rex.bind("ctrl+cmd+m", "beside_markdown")`.

The Markdown and editor actions run `git` and look up programs where Rex
runs, so they don't work yet for a pane on a remote host. Run `beside` on
that host instead.

## Configuration

```lua
require("rex-beside").setup{
  ratio = 45,              -- size of a new column or row, in percent (1-99)
  markdown_viewer = nil,   -- see below; nil picks one for you
  review_tool = nil,       -- "tuicr" or a table; see Review tools
  agent = {},              -- features agents use on their own; see Agent features
}
```

With Amber, put the same table in `opts`. An unknown or invalid option is
logged as a warning and the default is used, so a typo never stops the rest
of `init.lua` from loading.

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
rex.bind("ctrl+cmd+v", "beside_review")   -- reviews uncommitted changes beside you
rex.bind("ctrl+cmd+s", "beside_status")   -- lists side panes, focuses one
rex.bind("ctrl+cmd+w", "beside_close")    -- closes side panes, keeps editors
```

With Amber, the same options go in `opts`, and the `rex.bind` lines stay in
`init.lua`:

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
`$EDITOR`, then `nvim`, then `vi` (see [Edit files](#edit-files)). Run `beside --doctor` after a
`rex config reload` to see the ratio, viewer, editor and review tool it
picked up.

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

`open` runs in the repository root. A kind of review missing from `scopes`
is refused with the tool's name. `comments` runs there after the review
closes, with `{repo}` replaced by the root, and prints the comments as
JSON on stdout:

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
comment needs only `body`. A non-zero exit, or output that isn't this
object, means the comments couldn't be read: `beside` says so with the
tool's stderr and exits 1. `beside --review --json` prints the same shape.

## Agent features

Agents use beside on their own, without you asking. Each thing they use it
for is a feature you can turn off in `setup{}`:

```lua
agent = {
  changes = true,    -- show their changes and diffs with --review
  plans = true,      -- plans and reports they write in the Markdown pane
  output = true,     -- dev servers, tests and logs in a pane to watch
  slow_work = true,  -- a pane for work that takes a while (--after, --watch)
  files = true,      -- open files for you with --edit
  agents = true,     -- check for other agents before editing; clean up worktrees
}
```

All are on unless you set one to `false`. An agent then does what it would
without rex-beside, and uses that feature only when you ask for a pane.
`beside` itself keeps every feature for you. `beside --features` lists them,
and agents read that list (the session-start hook hands it to them).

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

The `rex-beside` skill tells an agent to check that it runs inside Rex,
to show what you should look at (a diff, a plan, a report, a file) beside
you instead of in chat, to leave out the [features](#agent-features) you
turned off, and to use one label per purpose (`devserver`, `tests`, `logs`). It
teaches it to arrange the tab for the work: documents and the editor in the
column on the right, logs, servers and test runs in the row below. It leaves
your viewer choice alone and doesn't open panes for output only the agent
needs to read.

It also tells the agent to notice when something it starts will take a
while, an infrastructure change, a deploy, a build, a long test suite, a
migration or a CI run, and to give you a pane that shows its progress:
`--after` for a slow command, `--watch` for a change that takes effect after
the command returns. The agent waits for the real end state (a finished
rollout, a synced app, a record with the new value), collects the result
without running past its own time limits, and tells you how it ended. It
closes the panes of work that succeeded and leaves failed ones open.
[skills/rex-beside/slow-work.md](skills/rex-beside/slow-work.md) has its
recipes for Terraform, Kubernetes, Helm, Argo CD, Flux, cert-manager, AWS,
GCP, Azure, DNS, builds, tests, migrations and CI, and a pattern for your own
tools. Read the skill in [skills/rex-beside/SKILL.md](skills/rex-beside/SKILL.md).

## Development

```sh
brew install stylua lua-language-server shellcheck prettier jq
make hooks   # lint before each commit
make fmt     # format Lua, Markdown and JSON
make lint    # StyLua, lua-language-server, shellcheck, Prettier
make test    # all tests
```

`make test` needs a running local Rex server. The tests create and remove
their own sessions. CI runs the lint and `make test-offline`: the unit tests
and the tests that need no Rex. `types/rex.lua` describes the Rex Lua API for the
language server.

[CONTRIBUTING.md](CONTRIBUTING.md) covers setup, checks and releases, and
[docs/architecture.md](docs/architecture.md) explains how the parts fit
together.

## Licence

MIT. See [LICENSE](LICENSE).
