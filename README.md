# rex-beside

[![CI](https://github.com/olujicz/rex-beside/actions/workflows/ci.yml/badge.svg)](https://github.com/olujicz/rex-beside/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/olujicz/rex-beside)](https://github.com/olujicz/rex-beside/releases/latest)
[![License: MIT](https://img.shields.io/github/license/olujicz/rex-beside)](LICENSE)

Side panes for [Rex](https://www.superlogical.com/rex). `beside` runs a
command, shows a Markdown file or opens your editor or review tool in a pane
next to the one you're typing in. Focus stays where it was. It is built for
coding agents, which can put a dev server, a test run or the plan they are
writing beside themselves while you watch, and it works just as well by hand.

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

Unlike Rex Markdown projects such as rex-md-viewer and mddog, rex-beside
doesn't render Markdown itself: it runs any command in a pane, uses the
viewer you already have, and comes with a skill for agents.

**Contents:** [Quick start](#quick-start) · [Demo](#demo) ·
[Install](#install) · [Usage](#usage) ·
[The agent skill](#what-the-agent-skill-does) ·
[Configuration](docs/configuration.md) ·
[Troubleshooting](#troubleshooting) · [Uninstall](#uninstall) ·
[Privacy](#privacy) · [Development](#development)

## Quick start

In a Rex pane:

```sh
git clone https://github.com/olujicz/rex-beside ~/.local/share/rex-beside
~/.local/share/rex-beside/install.sh
```

Add `require("rex-beside").setup{}` to your `init.lua` and run
`rex config reload`. Then try it:

```sh
beside doctor                     # check the setup
beside keys --install             # put the actions on ctrl+cmd+b, then a letter
beside run tests -w -- npm test   # run the tests beside you and wait for the result
beside show PLAN.md               # show a Markdown file beside you
```

## Demo

From a Rex pane in a clone of this repository:

```sh
demo/run.sh           # pauses a few seconds between steps
demo/run.sh --step    # waits for Enter before each step
```

It plays a coding agent working on a small project, with panes beside you:
a live plan, a dev server and a log tail, a failing test run that is fixed
and rerun in the same pane, a slow deploy moved to a pane, a watcher that
waits until the change is live, a pane refused because rex-beside didn't
open it, and a summary piped into the Markdown pane. It runs on a copy of
`demo/project` and closes its panes when it ends; `--keep` leaves them open.

## Requirements

Required:

- Rex 0.1.0-preview.25 or later (tested with 1.0.1).
- macOS or Linux, POSIX `sh`.
- A terminal Markdown viewer for `beside show` (see
  [Markdown viewers](docs/configuration.md#markdown-viewers)).

Optional:

- [leaf](https://leaf.dipxsy.app) for `beside view` (PDFs, EPUBs, Office
  files, pictures, web pages), `beside play` and `beside review`. It also
  becomes the Markdown viewer.
- [tuicr](https://tuicr.dev/) for `beside review` when leaf isn't installed.
- `jq` for `install.sh --skills` to add the agent hook.
- [Atuin](https://atuin.sh) 18.25 or later to hand off or resume captured conversations. Same-agent handoffs require an Atuin version with `resume --fork`.
- For readable `beside watch` panes, agents use these when they are
  installed and fall back to plain commands when not:
  [hwatch](https://github.com/blacknon/hwatch) for any command, and the
  kubectl plugins [status](https://github.com/bergerx/kubectl-status) and
  [tree](https://github.com/ahmetb/kubectl-tree) for Kubernetes rollouts.

## Install

### With Amber

[Amber](https://github.com/rawnly/amber) is a plugin manager for Rex. Add
rex-beside to your plugin list and run `amber install`:

```lua
amber.setup({
  plugins = {
    { "olujicz/rex-beside", version = "^0.3.0", opts = {}, build = "./install.sh --bin-only" },
  },
})
```

The build step links `beside` into `~/.local/bin`. `version` follows the
release tags (`vX.Y.Z`): before 1.0, `^0.3.0` matches 0.3.x only, so raise
it for a new 0.x release. Leave it out to track the main branch. See
[CHANGELOG.md](CHANGELOG.md).

### By hand

Clone and run `install.sh` as in [Quick start](#quick-start). It symlinks
the `rex-beside` module folder next to your `init.lua` and the `beside`
command into `~/.local/bin`. It doesn't edit `init.lua`: add
`require("rex-beside").setup{}` yourself, then run `rex config reload`.

`install.sh --uninstall` removes the links and the `beside keys` block,
and tells you to remove the `setup{}` line, which Rex can't load without
the module. `--prefix DIR` and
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

Antigravity (`agy`):

```sh
agy plugin install ~/src/rex-beside
```

Start a new session afterwards so the agent loads the skill.

All three plugins also bring a hook (`hooks/hooks.json` for Claude Code and
Codex, `hooks.json` for Antigravity) that runs at the start of each session.
In a Rex pane it tells the agent to use beside on its own, without waiting to
be asked, and lists the [agent features](#agent-features) you turned off.
For Claude Code and Codex a second hook notes your files when you send a
prompt, for `beside review --turn`, and for Claude Code a third one can
[wake it](#wake-an-idle-agent).
Outside Rex they do nothing (the first prints an empty `{}` for Antigravity). Codex asks you
to trust a new hook once before it runs it.

#### Without a plugin marketplace

Run `install.sh --skills`. For each agent you have installed, it links the
skill into `~/.claude/skills` (Claude Code), `~/.agents/skills` (Codex) or
`~/.gemini/config/skills` (Antigravity), and adds the hooks to
`~/.claude/settings.json`, `~/.codex/hooks.json` or
`~/.gemini/config/hooks.json` once, leaving the rest of the file as it is.
`--uninstall` takes them out again.

Adding the hooks needs `jq`. Without it, or when a file isn't valid JSON,
the installer says so and you add them yourself. Claude Code and Codex
use the same form; use the path to your checkout (`UserPromptSubmit` with
`hooks/turn-start.sh` goes next to this one, and
[hooks/wake.json](hooks/wake.json) shows the two for waking Claude Code):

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

In `~/.gemini/config/hooks.json` for Antigravity (`agy`), pass `--agy`:

```json
{
  "rex-beside": {
    "SessionStart": [
      {
        "type": "command",
        "command": "~/src/rex-beside/hooks/session-start.sh --agy"
      }
    ]
  }
}
```

Any other agent that reads Agent Skills can use
`npx skills add olujicz/rex-beside --skill rex-beside`.

### leaf

`beside view` and `beside review` work best with the
[leaf](https://leaf.dipxsy.app) reader, which also becomes the Markdown
viewer:

```sh
brew install deepanshumishraa/tap/leaf
```

Another program, `leaf-markdown-viewer`, also installs a `leaf` command but
only shows Markdown; `beside view` and `beside review` need the reader.

`leaf agent setup` installs leaf's own agent skills (`leaf-review`,
`leaf-plan`, `leaf-design` and others) and a hook that sends a plan to
`leaf plan` when an agent leaves plan mode. They work alongside
rex-beside, and `beside doctor` lists them. The rex-beside skill tells
agents which to use: `beside review` for your changes, `beside view` for
designs and boards, `beside show` for a plan you read, and `leaf plan` for
a plan you sign off with a verdict. Panes leaf opens itself aren't
tracked by beside.

## Usage

`beside COMMAND [ARGS...]`. `beside help` lists the commands and
`beside help COMMAND` (or `beside COMMAND --help`) gives all of a command's
options. Durations (`DUR`) are `30`, `30s`, `5m` or `1h`.

Outside Rex, `beside run` runs the command in the current terminal (`-w`
works there, `--timeout` doesn't). Everything else needs Rex.

### Run a command

```sh
beside run devserver -- npm run dev
beside run tests -w -- npm test
beside run logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
```

`run` prints the new pane's block ID and returns at once. `-w` waits for the
command, prints what the pane shows and exits with its status; `-k` keeps
the pane open after the command exits. Without them the pane closes when
the command succeeds or is stopped, and stays open when it fails, so you
see why. The command runs in your folder with
your `PATH` but Rex's other environment variables, so put any you need in
the command (`env AWS_PROFILE=prod make deploy`).

There is one pane per label per tab: running a label again replaces its
pane. rex-beside only replaces panes it opened, and won't replace one whose
command still runs unless you pass `--force` (as when you restart a dev
server).

`-p hidden` (for `run` and `watch`) runs the command out of sight, in a
minimized floating layer of your tab, for work you don't need to watch:

```sh
beside run tests -p hidden -w -- npm test   # output and status; the pane closes on success
beside run check -p hidden -- make lint     # closes on success, comes into view on failure
```

A hidden pane closes when its command succeeds or is stopped (with `-k` it
stays, still hidden). When the command fails, the float comes into view by
itself, without taking focus, and stays. A watch closes when it settles
and comes into view when `--fail` matches or it times out. `-w` reads a
hidden pane's output before closing it. Running the label again without
`-p` keeps it hidden. `--bar` can't be hidden.

To look at a hidden pane, move it into view; its command keeps running:

```sh
beside move devserver -p right    # into the right-hand stack (or below, saying so, when it's full)
beside move devserver -p hidden   # back into its minimized float
```

Only panes started with `-p hidden` can be moved: Rex decides when a pane
opens whether it closes when its command ends. One moved into view keeps
that behaviour: it closes when its command succeeds and stays when it fails.

### Commands that ask you

A command that will ask you something gets `--asks`. Its pane then reports
`blocked` instead of `working` until it exits, so Rex marks the tab as
waiting for you:

```sh
beside run login --asks -p below -- gh auth login
```

### Slow commands

When you don't know how long a command takes, give `-w` a time limit. If it
runs out, beside exits 75 ("still running") and the command keeps going in
its pane.

```sh
beside run build -w --timeout 30s -- make all   # fast: output and status; slow: exit 75
beside wait build                               # later: its output, exit with its status
beside wait build --timeout 5m                  # give up after 5 minutes: exit 75
```

`wait` reads the pane, so the pane must still be open: start the command
with `-k` or `-w` (without them, only a failure keeps the pane open). After a
hidden command succeeded, `wait` closes its pane once it has read it. A pane
closed before `wait` could start exits 3 and says so.

### Watch until done

`watch` runs a status command again and again, showing its latest output,
until the work has settled: the command succeeds, `--until` matches,
`--fail` matches (exit 1) or `--timeout` runs out (exit 124).

```sh
beside watch deploy --until "grep -q ready" -- kubectl get pods
beside watch deploy -w --every 10s --timeout 1h --fail "grep -q Failed" -- make status
```

The header shows the round, the time left and how long ago the output
last changed, so a stalled rollout stands out. Without `-w` it returns at
once; collect the result later with `beside wait deploy`.

For any long work (a pipeline, an Argo CD sync, a rollout, a migration, a
backup, DNS propagating), `--bar` makes the watch a progress bar in a
small pane (about 5 rows) right below yours, outside the side-pane stacks.
`--progress CHECK` says how far along it is: an `sh` command that reads
each round's output and prints `N/M`, `N of M` or `N%`. Rex gets the
percentage with the pane's state.

```sh
# Pods ready out of desired
beside watch api --bar --timeout 15m --progress cat --until "grep -q '^\([0-9]*\)/\1\$'" \
    -- kubectl get deploy api -o "jsonpath={.status.readyReplicas}/{.spec.replicas}"
# A GitLab pipeline: jobs done out of all
beside watch ci --bar --every 15s --timeout 1h \
    --progress "grep '^jobs'" --until "grep -q '^pipeline success'" \
    --fail "grep -Eq '^pipeline (failed|canceled)'" \
    -- glab ci get -F json --jq '"pipeline \(.status)", "jobs \([.jobs[] | select(.status == "success" or .status == "skipped")] | length)/\(.jobs | length)"'
```

```text
ci ██████████████████▋░░░░░░░░░░░░░ 58% · 7/12
⠹ round 9 · 2m13s elapsed · 57m47s left · changed 10s ago
› jobs 7/12
```

Without `--progress` the bar slides back and forth. When the watch fails
or times out, the pane shows the whole last output.

### Show Markdown and edit files

```sh
beside show PLAN.md                  # created if it doesn't exist yet
git log -5 | beside show             # piped Markdown
beside edit src/app.ts:42 README.md  # FILE, FILE:LINE or FILE:LINE:COL
```

There's one Markdown pane per tab, labelled `markdown`; showing another file
replaces it. Piping again updates the same pane, and piped files left for a
day are removed. Nothing piped in (`beside show </dev/null`) is a usage
error that leaves the pane as it was. The viewer is your own; see
[Markdown viewers](docs/configuration.md#markdown-viewers).

`edit` opens `$VISUAL`, else `$EDITOR`, else `nvim`, else `vi` in a pane
labelled `editor`, and moves focus there (`--no-focus` keeps it here).
Neovim is shared: later files open in the same Neovim, unsaved changes
kept. Any other editor can't be reached once it runs, so `edit` refuses
while its pane is open.

### View any document

```sh
beside view paper.pdf                  # PDF, EPUB, Word, PowerPoint, Excel, CSV, pictures, code
beside view https://example.com/post   # a web page
beside view app.db                     # a SQLite database, refreshed as it changes
beside view postgres://reader@db/app   # a PostgreSQL database (leaf 0.20 or later)
beside view model.glb                  # a 3D model: GLB, FBX, OBJ, STL or USDZ
beside view sketch.excalidraw          # a whiteboard, in leaf board
beside view home.leaf                  # a design canvas, in leaf design (macOS)
beside view --type md NOTES            # a file whose name doesn't show its format
```

`view` needs [leaf](https://leaf.dipxsy.app) (`brew install
deepanshumishraa/tap/leaf`), or a viewer you set as
[`file_viewer`](docs/configuration.md#file-viewer). There's one viewer pane
per tab, labelled `viewer`; viewing another file replaces it, and the file
reloads when it changes. Without leaf, a Markdown file still opens in the
Markdown pane. From the palette, View File Beside… opens leaf's own picker.

leaf also opens `.mdx` as Markdown, and 3D models in Rex on macOS. An
`.excalidraw` board opens in `leaf board`, where you draw and ask the agent
to draw with `@`; `leaf open` would only show its JSON. A `.leaf` design
opens in `leaf design`, and the comments you send there (`S`) go to the
agent that ran `beside view`. `--type` (`md`, `rst`, `html`, `txt` or a
language such as `py`) passes through to `leaf open --type`.

A PostgreSQL URL reaches leaf through a file only you can read, which is
deleted once leaf has it, so neither the URL nor your `PGPASSWORD` shows
in leaf's command line or in `beside status`. Give the password in
`PGPASSWORD`, not in the URL: a URL you type is in your shell history and,
while `beside` runs, in `ps`. Use a read-only role for shared databases.

### Play music

```sh
beside play ~/Music/song.mp3                     # an audio file
beside play https://www.youtube.com/watch?v=...  # a YouTube, SoundCloud, Bandcamp or Spotify link
beside play daft punk around the world           # the best match on YouTube Music
```

`play` needs a [leaf](https://leaf.dipxsy.app) that plays (`leaf upgrade`).
There's one music pane per tab, labelled `music`, just big enough for the
player's controls: a strip about 10 rows high below you or a column about
30 wide beside you, whichever takes less of your pane (`-p below` or
`-p right` picks one). Playing something else replaces it. A file that exists is played; other words are searched for,
except a path starting with `/`, `./` or `../`, which must exist. From the
palette, Play Music Beside… asks what to play.

### Review changes

```sh
beside review -w                        # review uncommitted changes, then print the comments
beside review -w --commits main..HEAD   # review commits instead
beside review -w --branch               # this branch, uncommitted changes too, against its merge base
beside review -w --turn                 # only what changed since your last prompt
beside review --comments                # the comments so far, without waiting
```

`review` opens your review tool ([leaf](https://leaf.dipxsy.app)'s diff
view, else [tuicr](https://tuicr.dev/), unless you set
[`review_tool`](docs/configuration.md#review-tools)) in a pane labelled
`review`, in a Git or jj repository. You read the diff and comment on
lines. With `-w`, beside waits until you close the review and prints your
comments:

```
Reviewed 2 of 3 files, 2 comments.

(review)
Looks good otherwise.

src/app.ts:42 (new)
Handle the empty list here.
```

`--turn` compares the files as they are now with how they were when you last
sent a prompt in that pane, committed or not. The turn-start hook notes that
(for Claude Code and Codex, in the Git repository the agent runs in) as a
commit no branch holds, which Git removes by itself later. It leaves your
index, branches and files alone. Any tool that reviews commits can show it.

The first line lets an agent tell "approved" from "closed without looking"
(`Nothing reviewed: ...`). In leaf you also note whole files and the whole
change, and send the review with a verdict: then `-w` prints
`Verdict: changes requested.` (or `approved`, `approved with notes`) and
leaf's review, every note under its file. `--json` prints the same as
JSON; `--all` adds comments from earlier reviews of the same changes.

### Status and closing

```sh
beside status                            # label, state, block ID, detail ([hidden] first for a hidden pane)
rex capture -b BLOCK-ID --trim --unwrap  # a pane's text
beside close tests                       # close one pane, even while it runs
beside close --finished                  # close the finished ones
beside close --all                       # close them all, running ones too
```

Command panes report working, done ("Finished in 12s"), error ("Exit 2
after 41s") or idle to Rex's tab and session indicators through the
[Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status).
Labels are only unique within a tab, so use the block ID with
`rex capture`.

`--finished` and `--all` leave the editor, the shared shell and agent
conversations (`beside handoff`, `beside resume`), and `--finished` also
leaves running commands. Close those by their label. Closing the editor refuses while
Neovim has unsaved changes, and always for other editors: quit them in
their pane.

### Where panes go

A tab has two places for side panes: a column on the right and a row below
your pane. `-p right` or `-p below` picks one, for `run`, `watch`, `show`,
`edit` and `review`. `run` and `watch` also take `-p hidden`, a minimized
float outside both places, and `beside move` moves such a pane between it
and the stacks (see Run a command).

```sh
beside show -p right PLAN.md                    # the document: full height
beside run devserver -p below -- npm run dev    # output: a row under you
beside run logs -- tail -f log/development.log  # joins the row below
```

Without `-p`, a label that is already open stays in its place, any other
pane goes where the tab's last one went, and the tab's first pane goes on
the right when your pane is at least 1.5 times as wide as tall (measured in
pixels), else below.

The first pane in a place takes `ratio` (45% by default) of your pane, and a
review takes `review_ratio` when you set one; later ones share that space
evenly. Closing one evens out the rest. The right
column is full height only when it comes first. A new pane that would get
under 30 columns or 6 rows goes in the other place if that has room, and
beside says so on stderr.

### Work together in a shared shell

For a deploy or a production change you may want your own hands on the
commands, with an agent beside you as a second pair of eyes. `cowork` opens
your normal login shell on the right of your pane, one per tab. You type and
press Enter there; the agent types suggestions at your prompt and follows
what happens.

```sh
beside cowork                         # open it, or get the tab's one: block ID
beside suggest 'kubectl get pods'     # type it at your prompt; you press Enter
beside next --timeout 90s             # wait for what happens next and print it
```

`suggest` never sends Enter. It types only when the shell sits at an empty
prompt, and otherwise refuses with exit 3 and says why (a command, `read` or
`ssh` running there, or text with a newline). It exits 4 when the line
doesn't show the text as sent, so check the line before you press Enter.

`next` prints a header and the new output, at most the last 200 lines. The
header is `finished (exit unknown)` once the shell is back at its prompt,
`still running: PROGRAM` once a program's output has been still for 3
seconds, or `full-screen program: PROGRAM` while an editor or pager holds
the screen. Its first look after opening only notes what is there. Exit
codes aren't visible from outside the shell, so the agent judges success
from the output.

Close the shared shell with `beside close cowork`, or type `exit` in it.

### Other agents

```sh
beside agents
beside agents --peek 3   # the last 20 lines of agent 3's screen
```

```
1  claude    working  12s  morning-dune    ~/Projects/app      feature/x  SAME CHECKOUT
2  codex     idle     4m   restless-ridge  ~/Projects/api      main
3  claude    blocked  2m   morning-marsh   ~/Projects/app-fix  fix/y      same repo, own worktree  Allow git checkout?
```

This lists the other coding agents in Rex (`claude`, `codex`, `opencode`,
`pi`, `gemini`, `aider`, `agy`) with their state, how long they have been in it,
session, the folder they started in and branch. `SAME CHECKOUT` marks one
working in your git checkout, where switching branches or committing would
get in its way. An agent counts while it runs another program in its
pane, such as `git` or a test. An agent's status message, such as what a blocked one
waits for, comes last. `--peek N` (a row number) or `--peek BLOCK` (a
pane's block ID) prints the end of that agent's screen. It only reads:
nothing is typed into another agent's pane and focus stays where it is.

### Hand off or resume a conversation

```sh
beside handoff codex                 # convert a thread or fork a Codex thread
beside handoff claude                # convert a thread or fork a Claude Code thread
beside handoff agy                   # convert a thread or fork an Antigravity thread
beside handoff --brief next.md codex # fresh session with a local handoff brief
beside resume 01a22dde2405           # an earlier conversation, by its Atuin id
beside resume --search "dns cutover" # or the best match for some words
```

With Atuin capturing threads (`atuin setup --threads`), Codex, Claude Code
and Antigravity (`agy`) can hand off to each other. A handoff to the same
agent forks the thread into a new session. Cross-agent handoffs also accept
the existing `pi` and `opencode` targets. Use `--thread ID` if several
conversations match or none changed since the agent started.

Use `--brief FILE` to start a fresh Codex, Claude Code or Antigravity session
from a local Markdown brief. The new session receives the path and reads the
brief from disk. Each brief opens a fresh pane and works without Atuin.
`beside doctor` checks the local Atuin executable, thread lookup, output
capture and support for `resume --fork`. Thread history and command output
capture are separate.

`beside resume` reopens an earlier conversation, in its own agent or with
`--in AGENT` in another. IDs accept unique prefixes. Handoff and resume open a
pane on the right by default and print the pane ID, agent and title. Repeating
a captured-thread handoff focuses its existing pane. A new agent pane gets
an available label and leaves other conversations open.

### Setup and version

```sh
beside doctor         # check the setup and show what it would use
beside doctor --fix   # and add the keys if they're missing
beside doctor --features  # just what agents use beside for on their own
beside version
```

`doctor` checks that you're in a Rex pane and that the module is loaded and
compatible with the command. It shows the Markdown viewer, editor and
review tool it would use, each agent feature and
whether it's on, whether it finds the agent skill and its session-start hook, the keys,
`jq` and whether the state file reads. Each line starts with `ok`, `WARN`,
`FAIL` or `--` (not checked here); `WARN` and `FAIL` lines end with the
fix, and a `FAIL` makes it exit 1.

### Palette and keys

rex-beside's actions are in the command palette under "Beside". To put
them on keys, ctrl+cmd+b, then `r` review, `m` markdown, `v` view, `e`
edit, `s` status, `c` close, `a` agents, `w` cowork, `h` handoff or `u`
resume:

```sh
beside keys               # print the block of rex.bind lines
beside keys --install     # add it to your Rex config and reload it
beside keys --uninstall   # take it out again
```

Show Hidden Panes… (palette only, no key) lists panes started with
`-p hidden` and brings the one you pick into view.

`--install` appends the block, marked `-- >>> rex-beside keys >>>`, to
`$REX_CONFIG` or `~/.config/rex/init.lua` unless it's there, and changes
no other line. Change a key by editing its line in the block. See also
[Actions](docs/configuration.md#actions).

### Upgrading from 0.1.0

0.1.0's flag forms are gone; each is now a command:

| 0.1.0                          | now                                     |
| ------------------------------ | --------------------------------------- |
| `beside LABEL -- CMD`          | `beside run LABEL -- CMD`               |
| `beside --watch LABEL -- CMD`  | `beside watch LABEL -- CMD`             |
| `beside FILE.md`, `\| beside`  | `beside show FILE.md`, `\| beside show` |
| `beside --review`, `--edit`, … | `beside review`, `beside edit`, …       |
| `beside --review-comments`     | `beside review --comments`              |

A flag form exits 2 and names the commands. `beside --features`
(the 0.1.0 session-start hook) and `beside --version` still work.

Three commands changed too:

| 0.1.0                     | now                        |
| ------------------------- | -------------------------- |
| `beside comments`         | `beside review --comments` |
| `beside features`         | `beside doctor --features` |
| `beside close` (no label) | `beside close --finished`  |
| `beside close --force`    | `beside close --all`       |

The old forms exit 2 and name the new one.

## What the agent skill does

The `rex-beside` skill tells an agent to:

- check that it runs inside Rex
- show what you should look at (a diff, a plan, a report, a file) beside you
  instead of in chat, and not open panes for output only it needs
- use one label per purpose (`devserver`, `tests`, `logs`)
- put documents and the editor in the right column; logs, servers and test
  runs in the row below
- give slow work (an infrastructure change, a deploy, a build, a long test
  suite, a migration, a CI run) a pane with `run -w --timeout` or `watch`,
  wait for the real end state, tell you how it ended, close the panes of
  work that succeeded and leave failed ones open
- run a command that asks you something (a `[y/N]`, `sudo`, a password, a
  login) in a pane below you, tell you what it asks, and leave the answer
  to you
- check for other agents before editing, use its own worktree when it shares
  a checkout, and remove that worktree and the merged branch afterwards,
  without forcing either
- hand its conversation to another agent when you ask ("give this to
  codex"), and reopen an earlier conversation when you refer back to it

[skills/rex-beside/SKILL.md](skills/rex-beside/SKILL.md) is the skill. It
sends the agent to a sub-file only when it needs one:
[slow-work.md](skills/rex-beside/slow-work.md) (recipes for Terraform,
Kubernetes, CI, long test suites and dev servers),
[cowork.md](skills/rex-beside/cowork.md),
[review.md](skills/rex-beside/review.md),
[agents.md](skills/rex-beside/agents.md) and
[threads.md](skills/rex-beside/threads.md).

## Agent features

Agents use beside on their own, without you asking. Each use is a feature
you can turn off in `setup{}`:

```lua
require("rex-beside").setup{
  agent = {
    changes = true,    -- show their changes and diffs with beside review
    plans = true,      -- plans and reports they write in the Markdown pane
    output = true,     -- dev servers, tests and logs in a pane to watch
    slow_work = true,  -- a pane for work that takes a while (-w --timeout, beside watch)
    hidden = true,     -- background work only they read, in a minimized float (-p hidden)
    prompts = true,    -- commands that ask you (y/N, passwords, logins) run in a pane you answer
    cowork = true,     -- work with you in a shared shell for deploys and production changes
    files = true,      -- open files for you with beside edit or view
    agents = true,     -- check for other agents before editing; clean up worktrees
    threads = true,    -- hand off a conversation or resume a captured thread
    wake = false,      -- wake an idle Claude Code session when a pane it opened ends
  },
}
```

All but `wake` are on unless you set one to `false`. With a feature off, an agent does
what it would without rex-beside and uses that feature only when you ask
for a pane. Your own `beside` commands keep every feature. `beside doctor`
lists them (`beside doctor --features` lists only them); the session-start hook hands that list to agents.

The other options (`ratio`, `review_ratio`, `markdown_viewer`, `file_viewer`,
`review_tool`) are in
[docs/configuration.md](docs/configuration.md).

### Wake an idle agent

An agent hears how a pane ended only while it waits for it. With
`wake = true`, Claude Code also hears about it after its turn has ended: when
a `run`, a `watch` or a `review` it opened ends, a new turn starts with a
line such as `tests: error, Exit 1 after 42s`. Results it already read and
commands you stopped don't wake it. It is off by default because each wake
is a turn you didn't ask for.

Waking goes through Claude Code's own background hooks, so nothing is
typed into its pane. beside wakes no other agent; those can ask with
`beside news`.

## Troubleshooting

Start with `beside doctor`: most `WARN` and `FAIL` lines end with their fix.

| Symptom                                                     | What to do                                                                                                                                        |
| ----------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| `beside: command not found`                                 | Add `~/.local/bin` to your `PATH`, or run `install.sh` again.                                                                                     |
| It says to add `setup{}` or to run `rex config reload`      | Add `require("rex-beside").setup{}` to your Rex `init.lua`, then run `rex config reload`. After an update, a reload is all it needs.              |
| `beside: not in a Rex pane`                                 | Outside Rex only `beside run LABEL -- CMD`, `doctor` and `version` work. Run the rest in a Rex pane (`$REX_BLOCK` set).                           |
| A pane opened below instead of on the right (or back)       | There was no room for it there; stderr says so. Close panes you're done with, or make the pane you type in bigger.                                |
| `beside show` doesn't follow your edits                     | Your viewer doesn't reload on change (leaf does). Run `beside show` again, or install [leaf](#leaf).                                              |
| `beside view` or `beside review` can't use your leaf        | It may be `leaf-markdown-viewer`, which only shows Markdown. Install the [leaf reader](#leaf).                                                    |
| `beside close --finished` or `--all` left panes open        | Both leave the editor, the shared shell and agent conversations, and `--finished` leaves running commands. Close those by their label.            |
| An editor stays open after a leaf review closes             | Pressing `e` in leaf's review opens your editor in a pane leaf makes, which beside doesn't track. Quit the editor to close it.                    |
| A leaf plan, review or design pane isn't in `beside status` | leaf opened it itself (its skills and plan-mode hook do). beside only tracks panes it opens, such as `beside review` and `beside view FILE.leaf`. |
| `beside agents` misses an agent                             | It knows `claude`, `codex`, `opencode`, `pi`, `gemini`, `aider` and `agy`. Another program isn't listed.                                          |
| A handoff says there are several threads, or none           | Pass the thread with `--thread ID`; `beside resume` lists them. Handoffs of captured threads need Atuin 18.25 or later.                           |
| Agents don't use beside on their own                        | `beside doctor` checks the skill and its session-start hook. Start a new agent session after installing them; Codex asks to trust the hook.       |

## Uninstall

1. Run `./install.sh --uninstall` in the checkout you installed from (with
   Amber, its folder for rex-beside). It removes the links, the
   `beside keys` block and the session-start hooks it added.
2. Remove `require("rex-beside").setup{}` from your Rex `init.lua`, and the
   plugin's entry from Amber's list if you installed it that way.
3. Run `rex config reload`.
4. Remove the agent skill: `/plugin uninstall rex-beside@rex-beside` in
   Claude Code, `codex plugin remove rex-beside@rex-beside` for Codex, or
   `agy plugin uninstall rex-beside` for Antigravity.

Open side panes stay until you close them. The state file
(`~/.local/state/rex-beside/panes.json`, or the folder `beside doctor`
names) only lists panes; delete it if you like.

## Privacy

rex-beside runs on your machine and sends nothing anywhere itself.

- It reads Rex's view of your panes: their programs, folders, status and,
  for `beside agents --peek` and the shared shell, their text.
- `beside agents` reads other agent panes' command lines with `ps` and
  their git branch. It never types into them.
- Handoffs read your Atuin threads, and Claude Code's
  `~/.claude/sessions/PID.json`, to find the conversation.
- The state file holds pane IDs, labels and places. For the shared shell
  it also keeps its prompt and the few hundred bytes of text before where
  it last read, to find its place again.
- The turn-start hook keeps a snapshot of your files in your repository's own
  `.git` folder, where Git later removes it. It is never pushed.
- A database password from `PGPASSWORD` goes to a file only you can read,
  which the viewer pane deletes as it starts.

The programs it starts do their own networking: the viewer opens a URL you
pass to `beside view`, and the agents and commands you run talk to their
own services.

## Development

```sh
brew install stylua lua-language-server shfmt shellcheck prettier jq
make hooks   # lint before each commit
make fmt     # format Lua, shell, Markdown and JSON
make lint    # StyLua, lua-language-server, shfmt, shellcheck, Prettier
make test    # all tests; needs a running local Rex server
```

CI runs the lint, `make test-offline` (the tests that need no Rex) and
`make test-scratch` (every test on a Rex server of its own).
[CONTRIBUTING.md](CONTRIBUTING.md) covers setup, checks and releases;
[docs/architecture.md](docs/architecture.md) explains how the parts fit
together.

## Licence

MIT. See [LICENSE](LICENSE).
