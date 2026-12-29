# Using beside

Every command with examples. `beside help` lists the commands, and
`beside help COMMAND` (or `beside COMMAND --help`) gives all of a command's
options. Durations are `30`, `30s`, `5m` or `1h`.

Outside Rex, `beside run` runs the command in the current terminal. `-w` works
there, `--timeout` doesn't. `doctor` and `version` work too; everything else
needs Rex.

**Contents:** [Run a command](#run-a-command) ·
[Commands that ask you](#commands-that-ask-you) ·
[Slow commands](#slow-commands) ·
[Watch until done](#watch-until-done) ·
[Show Markdown and edit files](#show-markdown-and-edit-files) ·
[View any document](#view-any-document) ·
[Play music](#play-music) ·
[Review changes](#review-changes) ·
[Status and closing](#status-and-closing) ·
[Where panes go](#where-panes-go) ·
[Work together in a shared shell](#work-together-in-a-shared-shell) ·
[Other agents](#other-agents) ·
[Hand off or resume a conversation](#hand-off-or-resume-a-conversation) ·
[Setup and version](#setup-and-version) ·
[Palette and keys](#palette-and-keys) ·
[Upgrading from 0.1.0](#upgrading-from-010)

## Run a command

```sh
beside run devserver -- npm run dev
beside run tests -w -- npm test
beside run logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
```

`run` prints the new pane's block ID and returns at once. `-w` waits for the
command, prints what the pane shows and exits with its status. `-k` keeps
the pane open after the command exits. Without them the pane closes when
the command succeeds or is stopped, and stays open when it fails, so you
see why.

The command runs in your folder with your `PATH`, but Rex's other
environment variables. Put any you need in the command
(`env AWS_PROFILE=prod make deploy`).

There is one pane per label per tab: running a label again replaces its
pane. rex-beside only replaces panes it opened. To replace one whose command
still runs, as when you restart a dev server, pass `--force`.

### Hidden panes

`-p hidden` (for `run` and `watch`) runs the command in a minimized floating layer
of your tab. Use it for work you don't need to watch:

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

## Commands that ask you

A command that will ask you something gets `--asks`. Its pane then reports
`blocked` instead of `working` until it exits, so Rex marks the tab as
waiting for you:

```sh
beside run login --asks -p below -- gh auth login
```

## Slow commands

When you don't know how long a command takes, give `-w` a time limit. If it
runs out, beside exits 75 ("still running") and the command keeps going in
its pane.

```sh
beside run build -w --timeout 30s -- make all   # fast: output and status; slow: exit 75
beside wait build                               # later: its output, exit with its status
beside wait build --timeout 5m                  # give up after 5 minutes: exit 75
```

`wait` reads the pane, so the pane must still be open. Start the command
with `-k` or `-w`; without them, only a failure keeps the pane open. After a
hidden command succeeded, `wait` closes its pane once it has read it. A pane
closed before `wait` could start exits 3 and says so, as does a command that
ended when the Rex server restarted.

## Watch until done

`watch` runs a status command again and again and shows its latest output.
It ends when the command succeeds or `--until` matches, when `--fail`
matches (exit 1), or when `--timeout` runs out (exit 124).

```sh
beside watch deploy --until "grep -q ready" -- kubectl get pods
beside watch deploy -w --every 10s --timeout 1h --fail "grep -q Failed" -- make status
```

The header shows the round, the time left and how long ago the output
last changed, so a stalled rollout stands out. Without `-w` it returns at
once; collect the result later with `beside wait deploy`.

`--bar` makes the watch a progress bar in a small pane (about 5 rows) right
below yours, outside the side-pane stacks. It suits long work such as a
pipeline, an Argo CD sync, a rollout, a migration or a backup.

`--progress CHECK` says how far along the work is. CHECK is an `sh` command
that reads each round's output and prints `N/M`, `N of M` or `N%`. Rex gets the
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

## Show Markdown and edit files

```sh
beside show PLAN.md                  # created if it doesn't exist yet
beside show --heading rollout PLAN.md  # start at the heading "Rollout"
git log -5 | beside show             # piped Markdown
beside edit src/app.ts:42 README.md  # FILE, FILE:LINE or FILE:LINE:COL
```

There's one Markdown pane per tab, labelled `markdown`; showing another file
replaces it. Piping again updates the same pane, and piped files left for a
day are removed. Nothing piped in (`beside show </dev/null`) is a usage
error that leaves the pane as it was. The viewer is your own; see
[Markdown viewers](configuration.md#markdown-viewers).

`--heading` takes the heading as in a Markdown link to it, with or without
the `#`: `setup` is the first "Setup", `setup-1` the second. It needs leaf
0.22.2 or later. Any other viewer shows the file from the top, and beside says
so on stderr. `beside view` takes it for Markdown files too.

`edit` opens `$VISUAL`, else `$EDITOR`, else `nvim`, else `vi` in a pane
labelled `editor`, and moves focus there (`--no-focus` keeps it here).
Neovim is shared: later files open in the same Neovim, unsaved changes
kept. Any other editor can't be reached once it runs, so `edit` refuses
while its pane is open.

## View any document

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
[`file_viewer`](configuration.md#file-viewer). There's one viewer pane
per tab, labelled `viewer`; viewing another file replaces it, and the file
reloads when it changes. Without leaf, a Markdown file still opens in the
Markdown pane. From the palette, View File Beside… opens leaf's own picker.

leaf also opens `.mdx` as Markdown, and 3D models in Rex on macOS. An
`.excalidraw` board opens in `leaf board`, where you draw and ask the agent
to draw with `@`. A `.leaf` design
opens in `leaf design`, and the comments you send there (`S`) go to the
agent that ran `beside view`. `--type` (`md`, `rst`, `html`, `txt` or a
language such as `py`) passes through to `leaf open --type`.

A PostgreSQL URL reaches leaf through a file only you can read, deleted once
leaf has it. Neither the URL nor your `PGPASSWORD` shows in leaf's command
line or in `beside status`. Give the password in `PGPASSWORD`, not in the
URL: a URL you type is in your shell history and, while `beside` runs, in
`ps`. Use a read-only role for shared databases.

## Play music

```sh
beside play ~/Music/song.mp3                     # an audio file
beside play https://www.youtube.com/watch?v=...  # a YouTube, SoundCloud, Bandcamp or Spotify link
beside play daft punk around the world           # the best match on YouTube Music
```

`play` needs a [leaf](https://leaf.dipxsy.app) that plays (`leaf upgrade`).
There's one music pane per tab, labelled `music`, just big enough for the
player's controls. It is a strip about 10 rows high below you or a column
about 30 wide beside you, whichever takes less of your pane. `-p below` or
`-p right` picks one. Playing something else replaces it.

A file that exists is played, and other words are searched for. A path
starting with `/`, `./` or `../` must exist. From the palette, Play Music
Beside… asks what to play.

## Review changes

```sh
beside review -w                        # review uncommitted changes, then print the comments
beside review -w --commits main..HEAD   # review commits instead
beside review -w --branch               # this branch, uncommitted changes too, against its merge base
beside review -w --base develop         # the same, against develop
beside review -w --staged               # only staged changes
beside review -w --turn                 # only what changed since your last prompt
beside review --comments                # the comments so far, without waiting
```

`review` opens your review tool ([leaf](https://leaf.dipxsy.app)'s diff
view, else [tuicr](https://tuicr.dev/), unless you set
[`review_tool`](configuration.md#review-tools)) in a pane labelled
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

The first line lets an agent tell "approved" from "closed without looking"
(`Nothing reviewed: ...`). `--json` prints the same as JSON, and `--all`
adds comments from earlier reviews of the same changes.

In leaf you can also note whole files and the whole change, and send the
review with a verdict. Then `-w` prints `Verdict: changes requested.` (or
`approved`, `approved with notes`) and leaf's review, every note under its
file.

### Review only the last turn

`--turn` compares the files as they are now with how they were when you last
sent a prompt in that pane. Changes count whether they are committed or not,
and any tool that reviews commits can show them.

It needs the turn-start hook, which [comes with the plugin](agents.md#hooks)
for Claude Code and Codex. The hook saves your files as a commit that no
branch holds, in the Git repository the agent runs in. Your index, branches
and files stay as they are, and Git removes the commit later. Untracked
files over 10 MB aren't saved, so a review of the turn doesn't show them.

## Status and closing

```sh
beside status                            # label, state, block ID, [hidden], ports, detail
rex capture -b BLOCK-ID --trim --unwrap  # a pane's text
beside close tests                       # close one pane, even while it runs
beside close --finished                  # close the finished ones
beside close --all                       # close them all, running ones too
```

Command panes report working, blocked, done ("Finished in 12s"), error
("Exit 2 after 41s") or idle to Rex's tab and session indicators through the
[Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status).
Labels are only unique within a tab, so use the block ID with
`rex capture`.

The ports a running command listens on come before its detail, so you see
where a dev server is:

```text
devserver      working   block:… localhost:5173 Running npm run dev
```

When the Rex server restarts, it brings your panes back with a shell in them,
not with the command. Such a pane is `restarted`: `--finished` closes it, and
the next `beside run`, `edit` or `review` with its label replaces it. Once you
run something in that shell it counts as running again.

`--finished` and `--all` leave the editor, the shared shell and agent
conversations (`beside handoff`, `beside resume`), and `--finished` also
leaves open reviews and running commands. Close those by their label.
Closing the editor refuses while Neovim has unsaved changes, and always for
other editors: quit them in their pane.

## Where panes go

A tab has two places for side panes: a column on the right and a row below
your pane. `-p right` or `-p below` picks one. `run` and `watch` also take
`-p hidden`, a minimized float outside both places
(see [Hidden panes](#hidden-panes)).

```sh
beside show -p right PLAN.md                    # the document: full height
beside run devserver -p below -- npm run dev    # output: a row under you
beside run logs -- tail -f log/development.log  # joins the row below
```

Without `-p`, a label that is already open stays in its place. Any other pane
goes where the tab's last one went. The tab's first pane goes on the right
when your pane is at least 1.5 times as wide as tall, measured in pixels,
else below.

The first pane in a place takes `ratio` (45% by default) of your pane, or
`review_ratio` for a review when you set one. Later ones share that space
evenly, and closing one evens out the rest. The right column is full height
only when it comes first.

A new pane needs at least 30 columns and 6 rows. With less, it goes in the
other place if that has room, and beside says so on stderr.

## Work together in a shared shell

For a deploy or a production change you may want to run the commands
yourself while an agent follows along. `cowork` opens
your normal login shell on the right of your pane, one per tab. You type and
press Enter there; the agent types suggestions at your prompt and follows
what happens.

```sh
beside cowork                         # open it, or get the tab's one: block ID
beside suggest 'kubectl get pods'     # type it at your prompt; you press Enter
beside next --timeout 90s             # wait for what happens next and print it
```

`suggest` never sends Enter. It types only when the shell sits at an empty
prompt. Otherwise it exits 3 and says why: a command, `read` or `ssh` runs
there, or the text has a newline. It exits 4 when the line
doesn't show the text as sent, so check the line before you press Enter.

`next` prints a header and the new output, at most the last 200 lines. The
header is one of these:

- `finished (exit unknown)`: the shell is back at its prompt
- `still running: PROGRAM`: the program printed nothing for 3 seconds
- `full-screen program: PROGRAM`: an editor or pager holds the screen

Its first look after opening only notes what is there. Exit
codes aren't visible from outside the shell, so the agent judges success
from the output.

Close the shared shell with `beside close cowork`, or type `exit` in it.

## Other agents

```sh
beside agents
beside agents --peek 3   # the last 20 lines of agent 3's screen
```

```
1  claude    working  12s  morning-dune    ~/Projects/app      feature/x  SAME CHECKOUT
2  codex     idle     4m   restless-ridge  ~/Projects/api      main
3  claude    blocked  2m   morning-marsh   ~/Projects/app-fix  fix/y      same repo, own worktree  Allow git checkout?
```

This lists the other coding agents in Rex: `claude`, `codex`, `opencode`,
`pi`, `gemini`, `aider` and `agy`. Each row has the agent's state and how long
it has been in it, then its session, start folder and branch. Its status
message comes last, such as what a blocked one waits for. An agent counts
while it runs another program in its pane, such as `git` or a test.

`SAME CHECKOUT` marks one working in your git checkout, where switching
branches or committing would get in its way.

`--peek N` (a row number) or `--peek BLOCK` (a
pane's block ID) prints the end of that agent's screen. It only reads:
nothing is typed into another agent's pane and focus stays where it is.

## Hand off or resume a conversation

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
a captured-thread handoff focuses its existing pane, unless a restart of the
Rex server left only a shell there. A new agent pane gets
an available label and leaves other conversations open.

## Setup and version

```sh
beside doctor         # check the setup and show what it would use
beside doctor --fix   # and add the keys if they're missing
beside doctor --features  # just what agents use beside for on their own
beside version
```

`doctor` checks that you're in a Rex pane and that the module is loaded and
compatible with the command. It shows the Markdown viewer, editor and
review tool it would use, and which agent features are on. It also looks for
the agent skill and its session-start hook, the keys and `jq`, and reads the
state file.

Each line starts with `ok`, `WARN`, `FAIL` or `--` (not checked here).
`WARN` and `FAIL` lines end with the fix, and a `FAIL` makes it exit 1.

## Palette and keys

rex-beside's actions are in the command palette under "Beside". `beside keys`
puts them on keys:

```sh
beside keys               # print the block of rex.bind lines
beside keys --install     # add it to your Rex config and reload it
beside keys --uninstall   # take it out again
```

Press ctrl+cmd+b, then a letter:

| Key | Action   | Key | Action  |
| --- | -------- | --- | ------- |
| `r` | review   | `c` | close   |
| `m` | markdown | `a` | agents  |
| `v` | view     | `w` | cowork  |
| `e` | edit     | `h` | handoff |
| `s` | status   | `u` | resume  |

Show Hidden Panes… (palette only, no key) lists panes started with
`-p hidden` and brings the one you pick into view.

`--install` appends the block, marked `-- >>> rex-beside keys >>>`, to
`$REX_CONFIG` or `~/.config/rex/init.lua` unless it's there, and changes
no other line. Change a key by editing its line in the block. See also
[Actions](configuration.md#actions).

## Upgrading from 0.1.0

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
