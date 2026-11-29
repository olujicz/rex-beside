# How rex-beside works

This is for people changing rex-beside. For using it, see the
[README](../README.md).

## The parts

rex-beside has a thin shell client and a Lua module that runs inside the
Rex server.

| Part                    | Runs in           | Does                                                                    |
| ----------------------- | ----------------- | ----------------------------------------------------------------------- |
| `bin/beside`            | the caller's pane | Parses options, reads stdin, `$PWD` and `PATH`, blocks for `-w`, exits. |
| `lua/rex-beside/*.lua`  | the Rex server    | Decides where panes go, opens and closes them, keeps the state file.    |
| `lua/rex-beside/run.sh` | a side pane       | Runs a pane's command and reports its state to Rex.                     |
| `follow.sh`             | a side pane       | Shows a detached job's output until the job ends.                       |
| `skills/rex-beside/`    | the agent         | Tells coding agents when and how to use `beside`.                       |

The shell side only does what needs the caller's shell. Everything about
panes is decided in Lua, so the palette actions and `rex do` get the same
behaviour as the command.

### Lua modules

`init.lua` registers the actions. Each other module holds one concern and
adds its functions to a shared internal table (`I`), which the tests reach
through `require("rex-beside")._internal`.

| Module     | Concern                                                               |
| ---------- | --------------------------------------------------------------------- |
| `core`     | The module table, the internal table and helpers every module uses.   |
| `config`   | `setup{}` options, checked with warnings, and the `--doctor` report.  |
| `state`    | The state file and the caller's tab as rex-beside sees it.            |
| `layout`   | Where a new pane goes and how stacks are evened out.                  |
| `panes`    | Opening, listing and closing side panes.                              |
| `jobs`     | Detached jobs (`--after`, `--watch`) and their labels.                |
| `viewer`   | Finding the Markdown viewer.                                          |
| `markdown` | Showing Markdown and the Markdown file picker.                        |
| `editor`   | `--edit`: the shared Neovim, or one pane for any other editor.        |
| `agents`   | `--agents`: other coding agents and whether they share your checkout. |
| `palette`  | Asking for arguments when an action runs from the palette or a key.   |
| `review`   | `--review`: review tool adapters, the review record, comment output.  |

## A call from start to end

`beside tests -- npm test` goes through these steps:

1. `bin/beside` parses the options and builds `key=value` arguments, with
   the command as a JSON array.
2. It runs `rex do beside_run label=tests argv='["npm","test"]' cwd=...`.
   Rex fills in the caller's pane from `REX_BLOCK`.
3. The `beside_run` action reads the tab's state, picks a place, splits a
   pane there and starts `run.sh tests npm test` in it.
4. `run.sh` reports `working` with the
   [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status),
   runs the command, then reports `done`, `error` or `idle`.
5. The action records the pane in the state file, evens out the stack and
   returns the block ID as JSON. `bin/beside` prints it.

With `-w`, `bin/beside` then runs `rex wait` on the block, captures the
pane's text and exits with the command's status.

Outside Rex (no `REX_BLOCK`), `bin/beside` runs the command, viewer or
editor in the current terminal instead.

## The state file

rex-beside only touches panes it opened. It records them in
`panes.json`, in the folder Rex gives the module (`ctx.data_dir`), else in
`$XDG_STATE_HOME/rex-beside/`.

The file is a JSON array with one entry per pane:

| Field              | Meaning                                                  |
| ------------------ | -------------------------------------------------------- |
| `session_id`       | The Rex session.                                         |
| `block_id`         | The pane.                                                |
| `window_id`        | The tab it was opened in.                                |
| `place`            | `right` or `below`.                                      |
| `detail`           | What `--status` shows while the pane has no status.      |
| `editor`           | `nvim` or `plain` for an editor pane.                    |
| `socket`, `nvim`   | The Neovim socket and program, for a Neovim pane.        |
| `file`             | The first file of a `plain` editor pane.                 |
| `job_dir`, `label` | The job folder and label, for a pane that follows a job. |
| `review`           | The review a `review` pane shows (see Reviews).          |

Writes go to a temporary file that is renamed over the old one, so a
reader never sees half a file. Each action reads the file, works out the
caller's tab (`I.tab_state`) and writes it back:

- Entries from other sessions are kept, since another Rex server may share
  the file.
- Entries of this session whose pane is gone are dropped, unless a job
  folder still holds their result, or they record a review, whose
  comments are read after its pane closes. The next review in the same
  repository replaces that record.

rex-beside never replaces or closes a pane missing from the state file.
Asking for a pane with its label is an error.

## Reviews

`beside --review` opens a review tool on the caller's repository, and the
comments come back through the `beside_review_comments` action.

A review tool is an adapter table in `review.lua`: the program, the argv
that opens it with a `{scope}` element, the args each scope (`worktree`,
`staged`, `commits`) puts there, and two functions. `snapshot` records what
the tool already holds before the pane opens. `result` turns the tool's
comments into the common result (`status`, `reviewed_files`, `files`,
`comments`), which `format_review` prints as text and `review_json` as
JSON. tuicr is built in. A `review_tool` table from `setup{}` becomes an
adapter whose `result` runs its `comments` command and checks the JSON it
prints.

`beside_review` stores a record on the pane's state entry: the tool (a
built-in's name or the custom table), the repository root, the scope and
revset, HEAD, when it opened (UTC), and the snapshot. For tuicr, the
review's session is the newest one updated since then for that scope (tuicr
reuses a session per change and deletes an empty one on exit, so none means
nothing was reviewed), and comments in the snapshot are left out unless
`all` is asked for.

With `-w`, `bin/beside` runs `rex wait` on the pane (with `--for` when
`--timeout` is given), then asks `beside_review_comments` with
`if_closed=1` and the pane's `block`, so a second review of the same
repository (from another tab) isn't taken for it. Opening a review drops
only the records of earlier reviews whose pane is gone. The action answers
`open` while the pane's tool still runs, raises when the tool failed (Rex
keeps its pane open with the error), and otherwise reads the comments.
`open` is how a timeout is told apart from a closed review, since `rex wait
--for` exits 1 for both.

## Where panes go

A tab has up to two stacks of side panes: a column on the right of the
caller and a row below it. `layout.lua` decides which one a new pane joins:

1. The place given with `-p`.
2. Else the place of the pane it replaces.
3. Else the place of the tab's most recent side pane.
4. Else the caller's shape on screen: on the right when the caller is at
   least 1.5 times as wide as it is tall, else below.

The shape is measured in pixels, from Rex's cell size. Measuring in
characters would put panes in different places on different displays,
fonts and scales.

The first pane in a stack takes `ratio`% of the caller (45 by default).
Later panes split the stack evenly, and the caller keeps its size. A new
pane needs at least 30 columns and 6 rows. When it would get less, it goes
in the other stack if that one has room, and the action returns a note that
`bin/beside` prints on stderr. A replaced pane keeps its place.

## Detached jobs

`--after` and `--watch` start a command that outlives the pane showing it.
Closing the pane or ending `beside` never stops it; only Ctrl+C in the pane
does.

### Starting one

1. `bin/beside` asks the `beside_job_check` action whether the label is
   free, then makes a job folder.
2. It starts `beside --_job run|watch` detached, in its own process group
   where the system allows (`setsid -f`, or `set -m`).
3. That runner runs the command (`run`), or polls it until it settles
   (`watch`), writing to the job folder.
4. A pane running `follow.sh DIR` shows the folder's output. For `--after`
   it opens only if the command is still running when the time is up.

### The job folder

Job folders live in `$TMPDIR/rex-beside-UID/job-XXXXXX`. `bin/beside`
creates the parent with mode 700 and refuses one that another user owns,
that others can write to, or that is a link.

The folder is the only channel between the runner, `follow.sh`,
`bin/beside` and the Lua module. Each file has one meaning:

| File        | Written by                | Meaning                                                                    |
| ----------- | ------------------------- | -------------------------------------------------------------------------- |
| `type`      | `bin/beside`              | `run` or `watch`. Never removed.                                           |
| `kind`      | `bin/beside`              | The same; present until the result is collected.                           |
| `label`     | `bin/beside`              | The job's label.                                                           |
| `started`   | runner                    | Start time, in seconds since the epoch.                                    |
| `pgid`      | runner                    | The runner's PID, which is its process group's ID when it leads one.       |
| `out`/`err` | runner (`run`)            | The command's stdout and stderr.                                           |
| `view`      | runner (`watch`)          | What the pane shows: a header, the last round's output and a closing line. |
| `status`    | runner                    | The exit status. Written last, by renaming `status.tmp`.                   |
| `lost`      | `bin/beside`, `follow.sh` | The runner died without writing `status`; `status` is then `1`.            |
| `followed`  | `follow.sh`               | A pane showed the job to its end.                                          |

From these files:

- **Running** means `kind` exists and `status` doesn't (`I.job_running`).
  A running job's label can't be reused or closed.
- **Known** means `kind` exists (`I.job_known`). The state file keeps the
  job's entry while it is known, so `beside --wait LABEL` can find it after
  its pane is closed.
- **Lost:** `bin/beside` (while waiting) and `follow.sh` check about once a
  second whether the runner's process and group are gone while `status` is
  missing. Either may write `lost` and `status` first.

### Collecting the result

`beside --wait LABEL`, or `-w`, waits for `status`, prints the output
(`out` and `err`, or `view` for a watch) and exits with the status. Then it
removes `kind`.

The folder itself is removed by whichever side finishes last. `bin/beside`
removes it if no pane followed the job or `followed` exists. `follow.sh`
removes it if `kind` is already gone. Folders whose `status` is more than a
day old are removed when the next job starts.

### Exit statuses

| Status | Meaning                                                   |
| ------ | --------------------------------------------------------- |
| 75     | Still running (`--after` time passed, or `--timeout`).    |
| 124    | A watch timed out.                                        |
| 130    | A watch was stopped with Ctrl+C.                          |
| 1      | A watch's `--fail` check matched, or the runner was lost. |

Any other status is the command's own.

`fmt_secs` and the lost-runner check exist in both `bin/beside` and
`follow.sh`. `follow.sh` runs from the module folder and `bin/beside` may
be installed alone, so they can't share a file. Change both together.

## Editors

`beside --edit` opens one editor pane per tab, labelled `editor`:

- **Neovim** starts with `--listen` on a socket in the state folder. Later
  files are sent to it with `--remote-expr` and `:drop`, so it is never
  replaced and its unsaved changes stay.
- **Any other editor** can't be reached once it runs, so `--edit` refuses
  while its pane is open.

`beside --close editor` asks Neovim for unsaved buffers first and refuses
if there are any or it doesn't answer. It always refuses another editor,
since it can't check it.

## Agents

`beside --agents` attaches to each Rex session to list its panes and reads
each terminal's foreground process. It matches the program name against
known agents. It reads the command line with `ps` when an interpreter such
as node or python runs the agent. `git rev-parse` in each agent's folder
tells whether it shares the caller's checkout or only its repository.
