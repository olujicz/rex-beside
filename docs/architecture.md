# How rex-beside works

This is for people changing rex-beside. For using it, see the
[README](../README.md).

## The parts

rex-beside has a thin shell client and a Lua module that runs inside the
Rex server.

| Part                    | Runs in             | Does                                                                    |
| ----------------------- | ------------------- | ----------------------------------------------------------------------- |
| `bin/beside`            | the caller's pane   | Parses options, reads stdin, `$PWD` and `PATH`, blocks for `-w`, exits. |
| `libexec/`              | the caller's pane   | `bin/beside`'s help text, Lua client and the shell it sources.          |
| `lua/rex-beside/*.lua`  | the Rex server      | Decides where panes go, opens and closes them, keeps the state file.    |
| `lua/rex-beside/run.sh` | a side pane         | Runs a pane's command and reports its state to Rex.                     |
| `reveal.lua`            | `rex do`, by run.sh | Brings a hidden pane whose command failed into view.                    |
| `watch.sh`              | a side pane         | Runs a `beside watch` status command until it settles, under `run.sh`.  |
| `status.sh`             | a side pane         | Sourced by both: the OSC 7501 report of a pane's state and progress.    |
| `snapshot.sh`           | hooks, the server   | Prints a commit of a repository's files as they are, for `--turn`.      |
| `hooks/`                | the agent           | Start-of-session note, turn snapshots and waking Claude Code.           |
| `database.sh`           | a side pane         | Reads and deletes a database URL's file, then runs leaf on the URL.     |
| `skills/rex-beside/`    | the agent           | Tells coding agents when and how to use `beside`.                       |

The shell side only does what needs the caller's shell. Everything about
panes is decided in Lua, so the palette actions and `rex do` get the same
behaviour as the command.

`bin/beside` reads every command's options in one loop. `edit`, `handoff` and
`resume` take only a few of them and refuse any other at once. `edit`'s files
are moved to the end of the arguments as they are read. The options are
checked in sh because a usage error must exit 2 outside Rex too, where no Lua
runs.

What the script doesn't need for every command lives in `libexec/`, which
it finds next to its own folder through the link `install.sh` made:

| File         | Holds                                                                                                    |
| ------------ | -------------------------------------------------------------------------------------------------------- |
| `help.txt`   | The help: the section after `[run]` is `beside help run`, the one after `[beside]` is `beside help`.     |
| `client.lua` | The client `rex_call` runs with `rex do` (see below), and the printers that format results for commands. |
| `wait.sh`    | Waiting: `-w`, `wait`, `review -w`, `review --comments`, `next` and `news`.                              |
| `keys.sh`    | `beside keys`: printing, adding and removing the block of key bindings.                                  |
| `doctor.sh`  | `beside doctor`'s checks that need no Rex server.                                                        |

Only `bin/beside` itself is a command; the `.sh` files are sourced and use
its variables and `rex_call`.

`beside doctor` is split between sh and Lua too. The `beside_doctor` action
(`Config.doctor_report`) reports on the module: its version, viewers, editor,
review tool, features, state file, `setup{}` options and Atuin.
`libexec/doctor.sh` checks what needs no Rex server, so the report still helps
outside a pane. It covers `rex` itself, the pane, the agent skill and
session-start hooks in the caller's `CLAUDE_CONFIG_DIR`, `CODEX_HOME`,
`~/.gemini/config` and home folder, the keys and `jq`.

### Lua modules

`init.lua` registers the actions. Each other module holds one concern and
keeps its functions in its own table, which any module gets with
`core.module("panes")` (named `Panes` there). `module` returns the same table
before and after the module is loaded, so modules use each other without
`require` cycles. `init.lua` loads them all before any action runs. Tests
reach every module's functions through one view,
`require("rex-beside")._internal`. Setting a function there replaces it in the
module that owns it. Modules call each other's functions and core's helpers
(`core.call`, `core.exec_ok`, `core.list_blocks`, …) through the table when
they run. A local copy made when the module loads would miss the replacement.

| Module     | Concern                                                                                   |
| ---------- | ----------------------------------------------------------------------------------------- |
| `core`     | The public table, the module registry and helpers every module uses.                      |
| `config`   | `setup{}` options, checked with warnings, and the `--doctor` report.                      |
| `state`    | The state file and the caller's tab as rex-beside sees it.                                |
| `layout`   | Where a new pane goes and how stacks are evened out.                                      |
| `panes`    | Opening, listing and closing side panes.                                                  |
| `viewer`   | Finding the Markdown viewer and the file viewer, and telling the two leafs apart.         |
| `markdown` | Showing Markdown and the Markdown file picker.                                            |
| `reader`   | `view`: any file or web page in the file viewer.                                          |
| `editor`   | `edit`: the shared Neovim, or one pane for any other editor.                              |
| `agents`   | `agents`: other coding agents and whether they share your checkout.                       |
| `palette`  | Asking for arguments when an action runs from the palette or a key, and the file pickers. |
| `review`   | `review`: review tool adapters, the review record, comment output.                        |
| `cowork`   | `cowork`, `suggest`, `next`: the shared shell, read from outside.                         |
| `news`     | `news`: which panes the caller opened have ended, for the wake hook.                      |
| `threads`  | `handoff`, `resume`: Atuin's agent threads, continued in a pane beside the caller.        |

## A call from start to end

`beside run tests -- npm test` goes through these steps:

1. `bin/beside` turns a command into internal flags (`review` into
   `--review`, …; it refuses them from the user), then parses the options and
   builds `key=value` arguments: one
   `argv[]=` per word of the command, so `argv[]=npm argv[]=test`.
2. `rex_call` writes them, each ended by a NUL, to a small Lua client,
   `libexec/client.lua`, run with `rex do`. The client gathers each `key[]`
   into a list, sent as a JSON array that Lua encodes, and calls the action
   with `rex.invoke`. It prints the result fields `bin/beside` asked for as
   plain lines, and a note on stderr. Some commands print more than fields:
   `status`, `agents`, `doctor --features`, `handoff`, `resume`, `suggest`,
   `next` and `close`. For those `bin/beside` names one of the client's
   printers (`@status`, …), which formats the result and exits with the
   command's status. The client ships with the script, so changing a printer
   needs no protocol change. Rex fills in the caller's pane from `REX_BLOCK`.
   No JSON is read or written in sh, and `rex do` never types the arguments,
   so they arrive exactly as given.
3. The `beside_run` action calls `Panes.open_beside`. That reads the tab's
   state, finds the panes the new one replaces (`replace_ids`) and picks a
   place and the pane to split (`plan_split`). It splits that pane and starts
   `run.sh tests npm test` in the new pane (`split_pane`).
4. `run.sh` reports `working` with the
   [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status),
   runs the command, then reports `done`, `error` or `idle`.
5. The action closes the panes it replaces (`close_replaced`), records
   the new pane in the state file (`record_pane`), evens out the stack and
   returns the block ID, which the client prints. Evening out is only for
   looks: when it fails, Rex's log says so and the action still succeeds.
   Anything that fails between the split and the record closes the new
   pane again, so no pane stays open that the state file doesn't hold.

`setup` stamps every action's result with the module's version and protocol.
When the protocol isn't the one in `bin/beside`, Rex is running an older or
newer module than the command. A module from before the stamp has none. In
both cases the client stops with a message to run `rex config reload`.
Versions may differ while the protocol matches.

`beside view postgres://…` never puts the URL in a command's arguments, where
`ps` would show its password. The action writes the URL and the caller's
`PGPASSWORD` to a new file only the user can read. It then starts `database.sh
FILE LEAF` in the viewer pane. `database.sh` reads the file, deletes it and
runs `leaf open --database-url` with them in its environment. When the pane
can't be opened, the action deletes the file.

With `-w`, `bin/beside` then runs `rex wait` on the block, captures the
pane's text and exits with the command's status.

Outside Rex (no `REX_BLOCK`), `bin/beside` runs a `-- CMD` in the current
terminal; everything else says it needs Rex.

## When an action fails

Whether a failure raises depends on whether the action has changed
anything yet:

- **Before anything changes** (bad arguments, a pane it may not replace,
  a Rex call that fails), the action raises. `core.call` raises for a
  failed Rex call; the client prints the error as `beside: …` and exits 1.
- **Between opening a pane and recording it**, the action closes the new pane
  again (`core.undo_split`), so no pane stays open unrecorded. It raises the
  error that stopped it, never the error of that close.
- **After the action took place**, it doesn't raise: the caller would be told
  it failed. What the user should know (the pane went elsewhere) goes in the
  result's `note`, which the client prints on stderr. A failure that only
  affects looks is logged with `rex.log("warn", …)`. An example is a resize
  Rex refuses while `Layout.balance` evens out the stacks; the other resizes
  still run.
- **Questions that may have no answer** (a pane's process, size, status or
  screen through `core.terminal_call`, the sessions to look at for
  `agents`) return nil, and the caller takes nil as "not known". A command
  Rex doesn't answer about counts as running: `--finished` leaves its pane,
  and replacing it needs `--force`.

## After a restart of the Rex server

Rex restores each pane with its block ID and label, so its entry still
matches, but with a shell where `run.sh`, the viewer or the editor ran. Each
entry therefore has the server's `instance_id` (`server.status`, new with
every server process). `Panes.restarted` is true when that differs from the
current one and a known shell is at its prompt in the pane. Such a pane is
`restarted` in `beside status`, counts as finished, and may be replaced or
closed even if it held an editor or a review. With anything else in the
foreground (the user's command, a program Rex resumed), no `instance` or no
answer, it counts as running. Agents and the cowork shell never count as
restarted. `wait.sh` exits 3 for one, as `rex wait` would wait for the shell.

A repeated handoff or resume does check an agent's pane the same way
(`Panes.left_at_shell`): with only a shell in it, the conversation opens in a
new pane and the old one stays.

## Panes on a remote host

Rex for Mac runs every action on the Mac, also for a pane on a remote host;
`ctx.server` is then set. `rex.call` goes to the session's server, but
`rex.exec`, `io.open` and `os.getenv` are the Mac's. So:

- Programs and file checks go through `core.host_exec`, which uses
  `rex.exec.session` (Rex Server 1.0.2 previews and 1.1.0) for a remote
  pane. Its output is what a terminal shows: no separate stderr, no NULs. Without it,
  `core.require_host` raises before anything opens.
- `core.script_argv` puts the text of `run.sh` or `watch.sh`, with
  `status.sh` in place, in the pane's command (`sh -c`), since the host has no
  copy. `reveal.lua` goes along as `BESIDE_REVEAL_TEXT`. This works with any Rex.
- Neovim's socket is in a new folder in the host's `/tmp`. It is asked with
  its output in a pipe and no input, since in a terminal it draws its screen
  and the answer is lost (`remote_expr` in `editor.lua`).
- `beside agents` runs `ps` and `git` on the host too. What can't be asked
  there leaves the branch and relation empty; this machine's answer would be
  about other folders.
- Reviews, databases, music, news and threads need files on both sides and
  refuse with `core.require_local`.

## The state file

rex-beside only touches panes it opened. It records them in
`panes.json`, in the folder Rex gives the module (`ctx.data_dir`), else in
`$XDG_STATE_HOME/rex-beside/`.

The file is a JSON array with one entry per pane:

| Field                      | Meaning                                                                 |
| -------------------------- | ----------------------------------------------------------------------- |
| `session_id`               | The Rex session.                                                        |
| `block_id`                 | The pane.                                                               |
| `window_id`                | The tab it was opened in.                                               |
| `owner`                    | The pane that opened it, for `beside news`.                             |
| `place`                    | `right`, `below` or `hidden` (`right` for the cowork shell too).        |
| `hidden`, `layer_id`       | A pane started hidden (kept); the float holding it while hidden.        |
| `detail`                   | What `beside status` shows while the pane has no status.                |
| `editor`                   | `nvim` or `plain` for an editor pane.                                   |
| `socket`, `nvim`           | The Neovim socket and program, for a Neovim pane.                       |
| `file`                     | The first file of a `plain` editor pane.                                |
| `review`                   | The review a `review` pane shows (see Reviews).                         |
| `cowork`                   | True for the cowork shell (see Cowork shell).                           |
| `seen`                     | Byte offset of the cowork shell's text already reported.                |
| `seen_anchor`              | The text just before `seen`, to find it again when offsets shift.       |
| `prompt`                   | The cowork shell's text before the cursor at an empty prompt.           |
| `pending`, `pending_since` | While something runs: the offset that must stay put, and since when.    |
| `pending_sum`              | A checksum of the output at `pending`, so a redrawn line counts as new. |
| `ran`, `fullscreen`        | A still-running report was made; a full-screen program was named.       |
| `instance`                 | The Rex server's `instance_id` when the pane was opened.                |
| `at`                       | When the entry's session last saved it (seconds).                       |

Several `beside` calls can run at once, from several agents or a script, each
reading the file. So no call writes back a snapshot it read earlier. An action
reads the file to work out the caller's tab (`State.tab_state`), and saves its
changes with `State.save_state`, which:

- takes a lock: the folder `panes.json.lock`, made with `mkdir` (atomic). Its
  `owner` file has a token of the call that holds it. The holder rewrites it
  (token and a count, `State.lock_beat`) between the Rex calls it makes, so a
  slow call isn't taken for a dead one. A waiter that sees the same owner text
  for 5 seconds takes the lock as left behind by a call that died, and breaks
  it. It first takes a second lock (`panes.json.lock.break`) and checks the
  token again, so two waiters never both break it. A `.lock.break` that stays
  5 seconds was left by a call that died while breaking, and is removed. A
  call removes the lock only while it holds its own token, and gives up after
  waiting 15 seconds in all. A beat checks the token first. A call whose lock
  was broken while it was slow stops, so it never writes beside the new
  holder. Its save starts once more from the top, without running `settle`
  again, whose panes may be closed. The held lock is kept per coroutine, as
  Rex may run several actions in one Lua state;
- reads the file again, lists the session's panes again, and merges in the
  action's changes (`State.merge_state`): entries it added or changed, and
  ones it removed (`st.removed`). A file that can't be read or decoded, or
  holds a JSON object instead of an array, is never written over. It is moved
  to `panes.json.bad.TIME`, with a warning in Rex's log, and the save starts
  afresh;
- when it records a new pane, closes another pane with the same label in that
  tab that a call running at the same time recorded (`Panes.settle_label`).
  The checks are those of a replace: while that pane's command runs, it
  refuses and closes the new pane, unless `force`;
- writes a temporary file and renames it over the old one, so a reader
  never sees half a file. When that fails, the action raises; a pane it
  just opened is closed again, since rex-beside would never touch it.

What the merge keeps:

- Entries of this session whose pane is gone are dropped, unless they
  record a review, whose comments are read after its pane closes. The next
  review in the same repository replaces that record.
- This session's live entries get `at`, the time of the last save.
- Entries of other sessions stay, since another Rex server may share the file.
  One is dropped when this server doesn't know its session and its `at` is
  more than a week old.

rex-beside never replaces or closes a pane missing from the state file. A pane
Rex fails to close stays recorded while Rex still lists it. When that pane was
being replaced, the new one is closed again and the call fails, so a label
never names two panes. Asking for a pane with its label is an error.

## Reviews

`beside review` opens a review tool on the caller's repository (its Git
root, else `jj root` for a Jujutsu repository without Git), and the
comments come back through the `beside_review_comments` action.

A review tool is an adapter table in `review.lua`. It names the program, the
argv that opens it with a `{scope}` element, and the args each scope puts
there. The scopes are `worktree`, `staged`, `commits`, `branch`, and `base`
for a branch with a named base. Its `result` function turns the tool's
comments into the common result: `status`, `reviewed_files`, `files`,
`verdict`, `review` and `comments`. `format_review` prints that as text and
`review_json` as JSON. leaf and tuicr are built in, tried in that order. A
tool's optional `usable` skips a program of the same name that can't review
(the leaf that only shows Markdown). A `review_tool` table from `setup{}`
becomes an adapter whose `result` runs its `comments` command and checks the
JSON it prints.

`beside_review` stores a record on the pane's state entry: the tool (a
built-in's name or the custom table), the repository root, the scope and
revset, and when it opened (UTC). For tuicr, the review's session is the
newest one updated since then for that scope. tuicr reuses a session per
change and deletes an empty one on exit, so none means nothing was reviewed.
Since the session is reused, comments created before the review opened
(tuicr's `created_at`) are left out unless `all` is asked for.

leaf saves comments under a key per diff (`diff:git:ROOT:working`, `:staged`
or `:range:REVSET`, ROOT resolved), with ids that only grow. Its optional
`before_open` adds the newest id to the record as the review opens; its
comments are those on the review's key with a larger id. When leaf's comments
can't be read then, the id is `"unknown"`. Reading the comments then fails and
says to use `--all`, so old ones never pass as new. A branch review's key ends
with the base leaf resolved, so it matches by prefix (`:branch:`).

A leaf whose `--help` lists `leaf review` opens the review there instead of in
`leaf diff` (the tool's `open_argv` swaps it), with `--result FILE`.
`before_open` makes a folder under `reviews/` beside the state file and
records `result_file` in it. leaf writes `{"outcome":"sent","verdict","text"}`
there when the user sends the review, or `{"outcome":"closed"}`; the result
then carries the verdict and leaf's text, which `format_review` prints in
place of the comments. No verdict and no comment is `nothing_reviewed`. A
result file goes with its record when a later review drops it, or when the
pane fails to open.

With `-w`, `bin/beside` runs `rex wait` on the pane, with `--for` when
`--timeout` is given. Then it asks `beside_review_comments` with `if_closed=1`
and the pane's `block`, so a second review of the same repository from another
tab isn't taken for it. Opening a review drops only the records of earlier
reviews whose pane is gone. The action answers `open` while the pane's tool
still runs. It raises when the tool failed; the pane runs under `run.sh`,
which keeps it open with the error. Otherwise it reads the comments. `open` is
how a timeout is told apart from a closed review, since `rex wait --for` exits
1 for both.

`--turn` is a commits review. `hooks/turn-start.sh` runs when the user sends a
prompt. `snapshot.sh` adds the working tree to a copy of the index and writes
it as a commit no ref points to, without untracked files over 10 MB, which Git
would copy at every change. The hook notes that commit in
`rex-beside/turn-BLOCK` in the repository's Git folder; each worktree has its
own. `beside_review` takes a second snapshot with the first as its parent and
reviews `FIRST..SECOND`, so it works with every tool that has a `commits`
scope. The Git folder, not the state folder, holds the note because the hook
and the Rex server may disagree about `$XDG_STATE_HOME`.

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
A review takes `review_ratio`% instead when it is set.
Later panes split the stack evenly, and the caller keeps its size. A new
pane needs at least 30 columns and 6 rows. When it would get less, it goes
in the other stack if that one has room, and the action returns a note that
`bin/beside` prints on stderr. A replaced pane keeps its place.

A hidden pane (`-p hidden`, only for `run` and `watch`) is no stack member.
`Panes.open_hidden` opens it without focus in a new floating layer of the
caller's tab (`session.new_layer` at `Panes.hidden_bounds`). It minimizes the
layer at once (`session.set_layer_state`). When that fails, it closes the
layer again and raises. Its entry has `place = "hidden"`, `hidden = true` and
the float's `layer_id`. `valid_place` doesn't know `hidden`, so `tab_place`
skips it. It has no rect in the caller's layout, so `stack_members` and
evening out skip it too, and the next pane picks its stack as before. Without
`-p`, a `run` or `watch` replacing a hidden pane is hidden too
(`opts.hideable`, which only `beside_run` sets). Any other action asking for
`hidden` raises, as does a progress bar.

The palette's Show Hidden Panes… (`beside_show_hidden`, `Palette.hidden_menu`)
lists the tab's panes that sit in a floating layer by `session.view`,
including a float that came into view after a failure. It doesn't go by the
state file, which lags when recording a move failed. It sets the picked layer
`normal` with `focus = true` and leaves the state file untouched.

`beside move LABEL -p PLACE` (action `beside_move`, `Panes.move_pane`) moves a
pane whose entry has `hidden = true`, keeping its block and process. Any other
pane is refused, since Rex fixed at creation whether it closes when its
command ends. The pane's current place comes from Rex (`Layout.float_layers`,
and the tiled rects), because the entry lags when recording an earlier move
failed.

- **Into a stack**, it restores the float first (`session.set_layer_state
normal`), since Rex moves only a block it shows. It plans the place with
  `plan_split` as for a new pane, without the pane itself. With no room there,
  the pane goes to the other stack, or stays if it is already in it, with a
  note. `session.move_block` gets the plan's anchor and split, and Rex removes
  the emptied float. When the move fails, the float is minimized again. The
  entry gets the new `place` and loses `layer_id`.

- **Into hidden**, `session.float_block` at `Panes.hidden_bounds` gives a new
  float, whose `layer_id` is recorded, then it is minimized. When Rex doesn't
  minimize it, the move has still taken place. The entry stays `hidden` and
  the action returns a note that it floats in view.

Both save the entry and even out the stacks. A failed save once the pane has
moved is a warning in the note, as for `beside close`. Moving to the place it
has does nothing, except that `-p hidden` minimizes the recorded float again.
That is for a failed pane: `reveal.lua` brings its float into view without
writing the state file, so its entry still says `hidden`.

`run.sh` keeps the environment it started with, so a pane moved into view
still closes on success and stays on failure. `reveal.lua` finds no float then
and does nothing. `wait_pane` closes it after a success too, from the status
line's sixth field (below).

A progress bar (`beside watch --bar`, `bar = true` in its entry) is no stack
member. It splits the caller below at `Panes.bar_rows` rows
(`Layout.bar_split`) and is never evened out. `tab_place` and `stack_members`
skip it, so the next pane still picks its stack as before.

## Waiting and watching

Everything runs in a pane; nothing is detached. A command's pane is its only
record, so closing the pane stops the command. To keep that from happening by
accident, `open_beside` refuses to replace a pane whose command still runs,
unless `force`. A bare `beside_close` leaves such panes open too, unless
`force`. A command still runs when `run.sh` reports `working`. It also does
when the entry is `wrapped` and `run.sh` still runs while the pane's last
report isn't its own: none yet, or one from the command itself, without
`app=beside`. Closing by label always closes. Viewers, editors and reviews
aren't commands and aren't guarded this way. Agent conversations (`agent =
true`, from `beside handoff` and `beside resume`) are never closed by a bare
`beside_close`, even with `force`.

- **`-w`** runs `rex wait` on the pane, which returns the command's exit
  status (`run.sh` exits with it), then captures the pane's text until two
  captures agree. `rex wait` also exits 1 when the pane closes first, so
  `bin/beside` checks the pane still exists. A pane gone after any other
  status closed itself after its command ended (one not kept), and that
  status is the result.
- **`-w --timeout DUR`** runs `rex wait --for DUR` first (with `0`, it only
  looks). That exits 1 on a timeout too, so `bin/beside` asks
  `beside_status` for the pane's state. Only an ended state (`done`,
  `error`, `idle`, `exited`) goes on as `-w`; any other, including one not
  reported yet, exits 75. An ended state the command reported itself while
  `run.sh` still runs shows as `running`, so it isn't taken for the end.
- **`beside wait LABEL`** finds the pane's block ID with `beside_status` and does
  the same. It reads the pane, so the pane must still be open.
- **`beside watch`** is `beside_run` with `watch=1`: Lua runs `watch.sh` under
  `run.sh` and keeps the pane. `watch.sh` runs the status command each round
  in the background and polls it, so it can cut off a round that runs past
  `--timeout`. It sends TERM to the round and every process under it, then
  KILL after a second for what is left. It redraws the pane with a header, the
  round's output and, at the end, a closing line. The header says how long ago
  the output last changed, compared with `cmp`. `-w` then waits as above. With
  `--progress`, a third check's output gives a percentage (`N/M`, `N of M`,
  `N%`), drawn as a bar and sent to Rex in an OSC 7501 `working` report with
  `progress` (`status.sh` holds the report code `run.sh` also uses). `--bar`
  swaps the output for its last line and redraws in place every second.

| Status | Meaning                                                       |
| ------ | ------------------------------------------------------------- |
| 75     | Still running (`--timeout` passed for `-w` or `beside wait`). |
| 124    | A watch timed out.                                            |
| 130    | A watch was stopped with Ctrl+C.                              |
| 1      | A watch's `--fail` check matched.                             |

Any other status is the command's own. A command pane gets Rex's environment,
not the caller's. Rex can set variables in a new terminal (the `env` option,
checked on 1.0.1), but rex-beside doesn't use that yet. `bin/beside` sends the
caller's `PATH` as `search_path`, and the pane runs `/usr/bin/env PATH=...
run.sh`. The command then at least finds programs where the caller does.

Rex closes a pane when its program exits, unless it failed within 250 ms
(`quick_exit_threshold_ms`) or was started with `exit = { on_completion =
false }`. Every pane `run.sh` runs gets that option, so a failure keeps its
pane however late it comes. `-k`, `-w` and a watch keep the pane. Without them
`run.sh` gets `BESIDE_CLOSE_UNLESS_FAILED=1` and closes the pane itself after
a status of 0, 130 or 143, the same way as a hidden pane below. A hidden pane
always gets the option, and `run.sh` decides its end itself, from
`BESIDE_HIDDEN=1`, `BESIDE_KEEP`, `BESIDE_SESSION` and `BESIDE_REVEAL`, which
`wrap_command` puts after `PATH=` in the `/usr/bin/env` prefix:

- status 0 (unless `BESIDE_KEEP`), 130 or 143: `rex block close
"$REX_BLOCK"`, which removes the float with it, from a background job
  0.3 s after `run.sh` exits (closing the block would kill `run.sh`, and
  `rex wait` would see a closed pane instead of the status);
- any other status: `rex do "$BESIDE_REVEAL"` (on a remote host, `rex do -`
  with `BESIDE_REVEAL_TEXT`). `reveal.lua` finds the
  floating layer holding `REX_BLOCK` in `session.view` and sets it
  `normal` with `focus = false`; it does nothing when the layer is gone.

Either call may fail; `run.sh` still exits with the command's status.
`beside_run` passes the user's `keep` (not a watch's forced one) as
`hidden_keep`, so a settled hidden watch closes. `-w` sends `keep`, so the
pane outlives a success. `wait_pane` reads it, then closes it when the status
is 0 and the status line's sixth field is `hidden`, unless `-k` was given. The
sixth field is the entry's `hidden`: started hidden, wherever it is now. The
fifth is its `place`, which `beside status` marks `[hidden]` while it is in a
float. The seventh has the TCP ports from `terminal.ports`, which
`Panes.pane_list` asks for only for running commands and viewers.

A review pane runs under `run.sh` too, so a tool that fails after the
250 ms still shows its error, and `beside review -w` reports the failure
instead of "nothing reviewed".

## Editors

`beside edit` opens one editor pane per tab, labelled `editor`:

- **Neovim** starts with `--listen` on a socket in the state folder. Later
  files are sent to it with `--remote-expr` and `:drop`, so it is never
  replaced and its unsaved changes stay. Starting one removes sockets Neovim
  left behind: ones that don't answer and that no entry in the state file
  uses. The file is read again just then, and once more after asking them, so
  another tab's new editor keeps its socket.
- **Any other editor** can't be reached once it runs, so `beside edit` refuses
  while its pane is open.

`beside close editor` asks Neovim for unsaved buffers first and refuses
if there are any or it doesn't answer. It always refuses another editor,
since it can't check it.

## News

With setup's `wake` feature on, `run.sh` gets `BESIDE_NEWS`, the folder
`news/OWNER` beside the state file, OWNER being the pane that opened it. When
its command ends on its own, it moves a one-line file named after its own
pane there. `beside_news` reads and removes those files and says whether a
pane of that owner still runs. Reading a result (`wait_pane`,
`beside_review_comments`) removes its file, since the caller knows. Opening a
pane removes the folders nobody touched for 30 days.

`beside news -w` looks in the folder every 2 seconds and asks Rex only when a
file is there, or once a minute. It ends when nothing runs any more or when
the program that ran the hook is gone. Each turn's end starts a new one, so it
also ends when a later `news -w` wrote its process ID to `.waiter`.
`hooks/wake.sh` runs it as Claude Code's `Stop` and `StopFailure` hook with
`asyncRewake`, where exit 2 starts a turn with the hook's stderr. Codex reads
`hooks/hooks.json` too and would run such a hook in the foreground. That is
why it is in `hooks/wake.json`, which only Claude Code's manifest names.

## Cowork shell

`beside cowork` opens one shared shell per tab, labelled `cowork`, on the
right of the caller (the same split as a pane that starts the right
stack). It runs Rex's default terminal, the user's login shell, unchanged.
Its entry has `cowork = true`, and it is not a stack member: one pane,
never evened out, skipped by `tab_place` and `stack_members`. A right
stack started while the shell is right of the caller splits the shell in
half instead of the caller, so the order is always caller, shell, stack. Like an editor, a command never replaces
it and `beside close --finished` or `--all` leaves it.

Two calls at once may both find no shell and open one. The one that records
its shell second sees the other's entry under the state file's lock, closes
its own and returns the first.

Nothing runs inside the shell for rex-beside. Everything comes from Rex's
view of the pane:

- **At its prompt or not**: `terminal.process`. The shell is idle when it is
  the foreground process, or (macOS) the only process between the
  foreground and `login`. Inside `ssh` or `kubectl exec` it never is.
- **`beside suggest`** also needs `terminal.input_mode` non-canonical (a line
  editor reading keys, not `read`). It reads the cursor's line from the `vt`
  format, which holds the scrollback and then one line per screen row. The
  cursor's row therefore counts from the end minus the screen's height
  (`terminal.size`). It is read from its end, as `beside next` reads the
  text, since Rex refuses a reply over 1 MiB; `area` (Rex Server 1.0.2
  previews and 1.1.0, ignored before) leaves the scrollback out. Escapes are stripped and cursor-forward becomes blanks;
  columns count wide characters as two and joiners as none. The line is empty
  when the text before the cursor is the `prompt` the entry remembers. A
  remembered prompt that changed since (folder, branch, clock) still counts
  when the line ends in the prompt's last character and blanks and holds that
  ending as often as the prompt does, so `$ echo 50% ` isn't taken for an
  empty `$ `. With no prompt known, the line is empty when it ends in a prompt
  character and a space (not `>` after a space, `>`, a digit or `&`, nor
  alone, not `read>`), and the cursor's cell holds nothing. `prompt` is noted
  at `beside next`'s first look while the shell is idle at an empty line, and
  again whenever a suggestion is typed, so `echo $ ` typed after a known
  prompt isn't taken for one. What follows further right (a right prompt)
  doesn't count. It writes with `terminal.write`, as a bracketed paste when
  mode 2004 is on, and never a newline or control character. Then it reads the
  line again for a second and returns a warning (exit 4) when it doesn't show
  the text.
- **`beside next`** polls `beside_cowork_next`, every 0.5 s at first, then
  every 1 s and 2 s while nothing happens. That reads the trimmed `text`
  format with `max_bytes` (`Cowork.screen_text`). It reads a short text whole.
  Of a longer one it reads only the end with `blob_read`, from just before
  `seen` (16 KB the first time). While `seen_anchor` (below) isn't in what it
  read, it reads further back, up to the last 900 KB. `seen` is a byte offset
  into the text: the end of the lines already reported. The first look only
  sets it. Rex drops a terminal's oldest lines once its scrollback (about 64
  MiB) is full, which moves every offset back. `seen_anchor` therefore keeps
  the 256 bytes before `seen`, and each look finds `seen` again as the end of
  the last copy of them at or before `seen`. When they're gone (after
  `clear`), it takes all the text as new, or for a tail says earlier lines
  aren't shown. When nothing new is there yet either, `seen` restarts at the
  cleared screen. A command run again after `clear`, the same text in the same
  place, is then reported too. A look has to come between: a `clear` and a
  rerun between two looks can't be told from the old text. The text's last
  line (no newline) is the cursor's: while the shell is idle it is the prompt,
  and lines are reported only once it is drawn. While something runs it is
  output, reported once nothing new came for 3 seconds. `pending` holds the
  offset that has to stay put. `pending_sum` is a checksum of the text, since
  a progress bar redrawn with `\r` changes the text but not the offset. While
  `terminal.modes` says the alternate screen is up, it names the program once
  and reads nothing, so a pager's screen is never taken for output. At most
  200 lines are printed. Exit status isn't visible from outside, so it says
  `exit unknown`.

## Agents

`beside agents` attaches to each Rex session to list its panes and reads each
terminal's process report: the foreground process, then the processes it runs
under (`ancestors`, nearest first). An agent running `git` in the foreground
therefore still counts. `Agents.pane_agent` returns the agent's own process,
whose folder and pid the report and handoffs use. It matches the program name
against known agents. It reads the command line with `ps` when an interpreter
such as node or python runs the agent. Only the script counts: the first word
after the interpreter's options, or the package after `npx`/`npm exec`. It
must be named after an agent written for that interpreter, or be inside its
package, so `node server.js --theme codex` and `python3 pi.py` aren't agents.
`git rev-parse` in each agent's folder tells whether it shares the caller's
checkout or only its repository. The branch comes from a separate `git
symbolic-ref`, since asking `rev-parse` for it fails in a repository with no
commits yet. The state, message and `updated_at` come from the root record of
the pane's `terminal.program_status`; "since" is `updated_at` against
`os.time()` in the server, so both use the server's clock. The report's
columns are program, state, session, folder, branch, relation, since and
message; new ones go at the end. `--peek` finds the row or block the same way
and prints the last 20 lines of `Cowork.screen_text`, read-only: it reads the
live screen (`area`), and when that holds fewer than 20 lines, the last 16 KB
of all the text, and further back only while that holds 20 lines or fewer.

## Threads

Captured-thread handoffs and `beside resume` read `atuin threads list` and
`search` as ndjson, leaving out subagents' threads (a search asks atuin
for at least 50, so a subagent's hits don't hide their conversation). A
thread id matches a whole `atuin_id` or harness session id first, then a
prefix of exactly one `atuin_id`; an empty id or a prefix of several is
refused.

A captured-thread handoff uses the caller's conversation or an explicit
`--thread`. Claude Code writes `sessions/PID.json` in `~/.claude`, or in
`CLAUDE_CONFIG_DIR` (the caller's, else the Rex server's), with its session
id and process start time (`procStart`, as `ps -o lstart` prints it in UTC).
When that start time is the pane's foreground process's, the thread with that
session id is the one.

Other agents say nothing outside themselves. The candidates are the agent's
threads in the pane's folder updated since its process started (from `ps`), or
in the last 15 minutes when that isn't known. A single one is the
conversation. None (the newest may be weeks old and another agent's) and
several (two agents of the same kind in one folder) are refused, naming the
ids to pass with `--thread`.

Codex, Claude Code and Antigravity (`agy`) use `atuin resume ID --fork` when
the destination matches the source. It checks for `--fork` support first.
Cross-agent handoff uses `--in HARNESS`. Side-pane state retains the source
thread, destination and fork mode so repeat requests can reuse the right pane.
Labels are suffixed when another pane already uses the base label. The caller's
pane and other conversations stay open.

`--brief FILE` takes a separate path. It resolves and checks the local file,
then starts the selected agent with a prompt referencing the path (positional
for Claude Code and Codex, `--prompt-interactive` for `agy`). Paths on the CLI
resolve against the command's directory.
The CLI checks that the loaded module supports brief handoffs before
opening a pane. The brief path skips Atuin entirely. The doctor action probes local thread
lookup with a one-record limit and separately reads the resolved thread
and command output capture settings. It prints status and errors without
printing captured records.
