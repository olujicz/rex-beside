# Changelog

Versions follow [Semantic Versioning](https://semver.org). Releases are
tagged `vX.Y.Z`, which is what Amber's `version = "^0.4.0"` ranges match
(before 1.0, only releases with the same second number).

## Unreleased

### Added

- `beside show --heading SLUG` and `beside view --heading SLUG` open a
  Markdown file at a heading, with leaf 0.22.2 or later. Other viewers show
  it from the top, with a note.
- `beside status` and the palette show the ports a running command listens
  on, such as `localhost:5173`.
- With Rex Server 1.1.0 (in preview; not the Mac app's 1.0.2, which has
  server 1.0.1), the actions for Markdown, files and editors work for a
  pane on a remote host. Older versions say what they need.
- `docs/ubuntu.md` explains how to install and configure rex-beside, leaf,
  tuicr and Atuin on Ubuntu and other Linux systems, where Homebrew isn't
  available, including the agent skills and Atuin's thread capture.

### Changed

- `beside agents --peek` and `beside suggest` read only the live screen on
  Rex Server 1.1.0.

- `beside close --finished` keeps a review that is still open. Close it by
  its label or with `--all`.
- Closing panes Rex refuses to close is an error that names them, or a note
  when others did close.
- The snapshots for `beside review --turn` leave out untracked files over
  10 MB, so a large file doesn't fill `.git` or slow down each prompt.
- `beside keys --install` refuses a config with a `return` at its top level
  that spans several lines, which the added lines would have broken.
- `beside handoff` and `beside resume` refuse `-` or an empty argument.

### Fixed

- A pane whose command ended when the Rex server restarted is `restarted`
  in `beside status`, not running. `--finished` closes it, a new pane with
  its label replaces it, and `beside wait` no longer waits for it forever.
- `beside suggest` works in a shared shell with over 1 MiB of scrollback,
  where it always said the line isn't empty.
- `beside run` and `watch` from the palette work for a pane on a remote
  host, which doesn't have rex-beside's scripts.
- A command Rex doesn't answer about counts as running, so `--finished`
  doesn't close it and its pane isn't replaced without `--force`.
- A review that opened is no longer reported as failed when the records of
  earlier ones can't be removed.
- Two `beside cowork` calls at once open one shared shell, not two, and a
  pane you labelled `cowork` yourself is an error instead of a second one.
- `beside show`, `view` and `play` refuse a folder or an unreadable file
  before they open a pane.
- `beside wait` and `-w --timeout` say so when Rex doesn't answer, instead
  of "no pane labelled" or "still running".
- `beside handoff` and `resume` read Atuin's output however it is spaced.
- News folders of panes long gone are removed.
- `beside handoff` and `resume` open a conversation again when a restart of
  the Rex server left only a shell in its pane, instead of going to that
  shell.
- `beside agents` for a pane on a remote host looks at the checkouts and
  programs there, not at this machine's, so `SAME CHECKOUT` is right.
- `beside handoff` and `resume` find the pane's Claude Code conversation
  when `CLAUDE_CONFIG_DIR` is set.

## 0.4.0 (2026-12-16)

### Added

- `beside run --asks` is for a command that asks you something: its pane
  reports `blocked` until it exits, so Rex marks the tab as waiting for you.
- `beside review --turn` reviews only what changed since your last prompt,
  committed or not, with any review tool that can review commits. The
  palette offers it as "Last turn". A new hook notes your files when you
  send a prompt: update the plugin, or run `install.sh --skills` again.
- `wake`, a feature that is off by default: with `agent = { wake = true }`,
  an idle Claude Code session gets a new turn when a pane it opened ends.
  `beside news` lists those panes for any agent.
- `beside run` and `beside watch` take `-p hidden`: the pane opens in a
  minimized floating layer of your tab, out of sight. It closes when its
  command succeeds or is stopped, or a watch settles. When the command fails,
  the pane comes into view without taking focus. `-k` keeps a succeeded or
  stopped one, still hidden. `-w` reads its output, then closes it.
  `beside status` marks such panes `[hidden]`. It needs a Rex with floating
  layers, and `--bar` can't be hidden.
- `beside move LABEL -p PLACE` brings a pane started with `-p hidden` into
  view (`-p right` or `-p below`) or hides it again (`-p hidden`), keeping
  its command running. Panes started visible can't be moved.
- The palette's Show Hidden Panes… (`beside_show_hidden`) lists the tab's
  hidden panes and brings the one you pick into view with the cursor, with
  no key of its own.
- `beside review --branch` reviews the branch and its uncommitted changes
  against its merge base, and `--base REF` against REF, with leaf (or a
  `review_tool` with `branch` and `base` scopes). The palette's
  "This branch vs main" uses it with leaf, so uncommitted changes show too.
- `beside play FILE|URL|WORDS...` plays an audio file, a YouTube,
  SoundCloud, Bandcamp or Spotify link, or the best match for some words
  in leaf, in a `music` pane just big enough for the player's controls:
  a strip below you or a column beside you, whichever takes less of your
  pane. Another one replaces it in the same slot. The
  palette's Play Music Beside… asks what to play.
- `beside view --type TYPE FILE` reads a file whose name doesn't show its
  format (`md`, `rst`, `html`, `txt` or a language), through
  `leaf open --type`.
- `beside view` opens an `.excalidraw` whiteboard in `leaf board`, where
  `leaf open` only showed its JSON, and a `.leaf` design in `leaf design`
  (macOS), whose comments go to the pane that ran `beside view`.
- Antigravity (`agy`) support: native plugin manifest
  (`.antigravity-plugin/plugin.json`) and root `hooks.json`, `--agy` JSON
  output in `hooks/session-start.sh`, skill and hook installation in
  `install.sh --skills` and checks in `beside doctor` for
  `~/.gemini/config`, and `beside handoff` / `beside resume` / `--brief`
  support for `agy` (Atuin's `antigravity` harness).
- New agent feature `prompts` (on by default; `setup{ agent = { prompts = false } }`
  turns it off): a command that asks the user something (a `[y/N]`,
  `sudo`, a password, an interactive login) runs in a pane below them.
  The agent says what it asks and what the choices mean, leaves the
  answer to the user, then checks the result.
- New agent feature `hidden` (on by default; `setup{ agent = { hidden = false } }`
  turns it off): agents run background work only they read in a hidden
  pane, and say when a failure brings one into view.
- `beside review` works in a Jujutsu (jj) repository without Git, as
  leaf 0.21.2 does; `--staged` there says jj has no staging area.
- `beside doctor` lists leaf's own agent skills and plan-review hooks
  (from `leaf agent setup`) when they're installed.

### Changed

- A `beside run` pane whose command fails stays open, so you see why,
  however long the command ran. Before, Rex kept it only when the command
  failed within a quarter of a second. A success or a stop still closes
  it, and `-k` still keeps it.
- `beside review` with leaf 0.16 or later opens `leaf review` instead of
  `leaf diff`: you also note whole files and the whole change, and send
  the review with a verdict. `beside review -w` then prints
  `Verdict: approved` (or `approved with notes`, `changes requested`) and
  leaf's review, every note under its file; `--json` adds `verdict` and
  `review`. Closing leaf without a verdict or a comment is
  `Nothing reviewed`.
- `beside run LABEL` without `--` and a command is a usage error. Before,
  it showed a file named LABEL as Markdown (or created `LABEL.md`).
- `beside` keeps its help text and some helpers in `libexec/`, next to
  `bin/`, and finds them through the link `install.sh` makes. A copy of
  `bin/beside` on its own, without the checkout, now stops with a message
  saying so.
- The agent skill says which of leaf's skills and beside's commands to
  use: `beside review` over `leaf-review`, `beside view` for designs,
  `beside show` for a plan to read and `leaf plan` for a plan to sign off.
  It and the README say that panes leaf opens itself, such as the editor
  `e` opens from a review, aren't beside's to close.
- The README and `beside help view` mention what leaf now opens: 3D
  models (GLB, FBX, OBJ, STL, USDZ), `.mdx`, boards and designs.
- The README is shorter. The full command guide, the agent setup and
  troubleshooting moved to `docs/`.
- The README's Amber example installs 0.4.x. The `^0.1.0` range it showed
  before stayed on 0.1.0. Change it in your `init.lua` too, then run
  `amber update`.
- `make test-scratch` runs the tests on a Rex server of their own, and CI
  runs them all that way with the latest stable Rex.
- The module's protocol is 5. Run `rex config reload` after updating.

### Fixed

- A command that reports a status of its own to Rex (`blocked` at a
  question, `done` after a step) still counts as running until it exits.
  Before, `beside run` with its label replaced it and `beside close` closed
  it without `--force`, and after `done`, `error` or `idle`, `--timeout` with
  `-w` or `beside wait` was ignored. `beside status` shows such a pane as
  `running`, or `blocked` while it waits for you.
- A command that has only just started counts as running: `beside run`
  with its label no longer replaces it without `--force`, and closing the
  finished panes keeps it. Before, on a busy machine, it counted as
  finished until it first reported its state.
- A review tool that fails keeps its pane open with the error, however
  long it ran first, and `beside review -w` says it failed. Before, one
  that took longer than a quarter of a second to fail lost its pane, and
  the review said nothing was reviewed.
- A review pane no longer sometimes stays open and finished after a review on
  a busy machine.
- Two `beside` calls no longer write the state file at once. Before, a
  call that stalled long enough to have its lock broken could take the
  lock back from the call that broke it, and panes it recorded could be
  lost.
- `beside close` reports success when only recording the change fails. It
  warns on stderr instead of exiting 1 over a pane that did close.
- A save whose lock another call broke while it was slow tries once more,
  so replacing a pane no longer closes both the old and the new one then.
- `beside suggest` no longer undoes what a `beside next` running at the
  same time recorded, which made `next` report the same output twice.
- `beside edit FILE:LINE` with VS Code, Cursor, Codium or Windsurf opens
  `-g FILE:LINE`, and with Zed or Sublime Text `FILE:LINE`, instead of
  also opening an empty file named `+LINE`.
- `beside edit` with Neovim refuses while another editor's pane is open,
  with the same message as other editors. A Neovim pane that opened but
  couldn't open every file says so in a note instead of failing.
- The palette's View File Beside refuses a `file_viewer` from `setup{}`
  (which has no picker) instead of starting it without a file.
- `beside agents` finds an agent while it runs another program in its
  pane, such as `git` or a test, and knows the Antigravity CLI (`agy`)
  and OpenCode started from its npm package. Handoffs find such an
  agent's conversation too.
- When the module loaded in Rex is too old for what a command sends,
  beside says to run `rex config reload` instead of only showing the
  module's error.
- `beside doctor` no longer warns about a missing Codex hook when
  `~/.agents` exists but Codex isn't installed.
- `beside help close` no longer says closing a pane by label needs
  `--force` while it runs; it never did.
- `beside help beside` shows the list of commands, as `beside help` does,
  instead of saying there is no command `beside`.

## 0.3.0 (2026-12-04)

- `beside watch --bar` on Linux no longer puts a blank line after each
  line it draws, which pushed the bar off a short pane.
- `beside doctor` reads Atuin's readiness right when `setup{}` has
  warnings, instead of reporting an unknown status.
- `beside edit FILE -p` with no place after `-p` is a usage error instead
  of taking the first file as the place.
- `beside show` and `beside view` say when they can't enter a file's
  folder instead of using a file at `/`.
- `beside wait` says when the pane closed before it could wait (exit 3),
  and `--timeout 0` for a review no longer calls `rex wait --for 0s`.
- `$VISUAL` and `$EDITOR` are split as the shell would, so quoted words
  such as `emacsclient -a ''` or a path with spaces work.
- `beside agents` counts only the script an interpreter runs, so
  `node server.js --theme codex` or `python3 pi.py` is no longer an agent,
  and it finds agents run with `npx` or `npm exec`.
- `beside review --comments` with leaf no longer returns old comments as
  new when leaf's comments couldn't be read as the review opened.
- `beside next` waits while a progress bar redraws in place, instead of
  calling it still after 3 seconds.
- The palette's thread picker keeps this folder's older threads, and its
  file pickers work in repositories too large for one `stat` call. Run
  Command Beside… returns its pane's block ID and note.
- Opening a database whose URL file is gone says so in one line.

- `beside keys` and `install.sh` replace Rex's config and the agents'
  settings whole (a temporary file renamed over the target, keeping its
  mode and links), so a full disk or an interrupt never leaves them cut
  short. A Rex config reload that fails after the edit is a note, not a
  failure, so uninstalling no longer asks you to remove a block it removed.
- An action no longer reports an error for a pane it opened: evening out
  the stack can fail without failing the action, and `beside edit` with
  several files says in a note when Neovim doesn't answer.
- The state file's lock survives a slow call (the holder says it is still
  working) and a call that died while breaking a stale lock. A state file
  holding a JSON object, or an entry with a bad time, is set aside or
  mended instead of blocking every save.
- `beside status`, `beside agents` and thread titles drop control
  characters, so another pane's message or a conversation title can't
  send escape sequences to your terminal or shift `beside wait`'s fields.
- `beside watch` keeps its files in a private folder.

- `beside view` no longer shows part of a database password in `beside
status` when the password holds `?` or `#`.
- `beside next` reports a command run again after `clear` instead of
  taking its output for what it already reported, and reads only the
  last 900 KB of a long scrollback, as intended, instead of all of it.
- `beside suggest` no longer types after text the user has started typing
  when the shell's prompt changed since it was last seen (`$ echo 50% `).
- `beside handoff` refuses, and names the newest conversation to pass
  with `--thread`, when none of the agent's conversations changed since it
  started, instead of handing off an old one that may be another agent's.

- Codex and Claude Code can hand off to each other or fork into another
  session of the same agent. `beside handoff --brief FILE AGENT` opens a
  fresh session from a local brief without requiring Atuin.
- `beside doctor` tests Atuin thread lookup and reports command output
  capture separately.

- `beside watch --bar` shows long work (a pipeline, a sync, a rollout, a
  migration) as a progress bar in a small pane (about 5 rows) right below yours, outside
  the stacks: the bar, the times and the output's last line, with the
  whole output only when the watch fails or times out.
  `--progress CHECK` reads `N/M`, `N of M` or `N%` from each round's output
  for the bar, and Rex gets the percentage with the pane's state.
- `beside view` opens SQLite databases (refreshed as they change) and
  `postgres://` URLs in leaf 0.20. Your `PGPASSWORD` never shows in a
  command line, and `beside status` shows no password.

## 0.2.0 (2026-12-01)

- The agent skill is half as long: SKILL.md keeps the common path, and
  reviews, other agents and conversation handoff moved to `review.md`,
  `agents.md` and `threads.md`, read only when needed.
- **Breaking:** 0.1.0's flag forms (`beside LABEL -- CMD`,
  `beside FILE.md`, `beside --review`, ...) are gone; use the commands.
  A flag form exits 2 and names them. `beside --features` and
  `beside --version` still work. The README's "Upgrading from 0.1.0"
  maps each one.
- **Breaking:** `beside comments` became `beside review --comments`, and
  `beside features` became `beside doctor --features`; `beside doctor`
  now shows each feature on its own line. The old commands exit 2 and
  name the new form. The session-start hook uses `beside doctor --features`.
- **Breaking:** a bare `beside close` refuses (exit 2) instead of closing
  every finished pane. `beside close --finished` does that now, and
  `beside close --all` replaces a bare `beside close --force`.
- `beside run review -- CMD` (or any pane labelled like an open review)
  no longer replaces the review; only a new `beside review` does, since
  the old one may hold comments not yet sent.
- `install.sh --uninstall` also removes the `beside keys` block from the
  Rex config and says to remove the `setup{}` line, so Rex doesn't fail
  to load its config after the module is gone.
- `beside doctor` and `install.sh` look for Codex in `$CODEX_HOME` when
  it is set, so doctor no longer warns about a hook that is there.
- `beside agents` numbers its rows and shows how long each agent has been
  in its state and, last, its status message, such as what a blocked one
  waits for. The report's new columns (since, message) come after the old
  ones. `beside agents --peek N` (or a block ID) prints the last 20 lines
  of that agent's screen without typing into or focusing its pane; a row
  or block that is no agent exits 2.
- `beside keys` prints a block of `rex.bind` lines that puts beside's
  actions on ctrl+cmd+b, then a letter; `--install` appends it to the Rex
  config once and reloads it, and `--uninstall` removes just that block.
- `beside doctor` prints `ok`, `WARN`, `FAIL` or `--` lines, each `WARN`
  and `FAIL` with its fix, and also checks the keys, the session-start
  hook, `jq` and the state file; `doctor --fix` adds missing keys.
- `review_ratio` in `setup{}` sizes the review pane on its own, so a
  review can take, say, 70% of your pane while other panes keep `ratio`.
  `beside doctor` shows it when it differs from `ratio`.
- `beside review` uses leaf's diff view (leaf.dipxsy.app) when it is
  installed, and tuicr otherwise. leaf also reviews staged changes
  (`--staged`). The comments you write in leaf come back through
  `beside review -w` and `beside comments` as tuicr's do. Set
  `review_tool = "tuicr"` to keep tuicr.
- `beside status` shows a side pane's exit status (`exit 3`, or the signal
  that killed it) instead of `exit table: 0x…` once its viewer, editor or
  other program without the run wrapper has ended.
- `beside view FILE|URL` shows any file or web page (PDF, EPUB, Word,
  PowerPoint, Excel, CSV, pictures, HTML, code) in a pane labelled
  `viewer`, with the leaf reader from leaf.dipxsy.app or setup's new
  `file_viewer`. The palette's View File Beside… opens leaf's picker.
- With the leaf reader installed, `beside show` runs it as `leaf open`;
  `leaf-markdown-viewer` still gets `leaf -w`. rex-beside tells the two
  apart by their `--help`. `beside doctor` names the file viewer.

- A command name before `--` is that command, never a label:
  `beside suggest -- echo X` no longer runs `echo X`, and
  `beside watch -w -- CMD` without a label is a usage error instead of a
  pane labelled `watch`. `beside suggest -- TEXT` types TEXT. To label a
  pane `status` or `run`, use `beside run status -- CMD`.
- `beside show` (or plain `beside`) with nothing on stdin is a usage error
  and keeps the last piped document, instead of showing an empty one.
- A pipe into `beside show` that is interrupted no longer leaves a
  `part.*` file in `$TMPDIR/rex-beside-UID`; old ones are removed.
- A pane's title and message in Rex never end in half a UTF-8 character
  when cut to length.
- `beside watch` also stops processes a status command starts when told
  to stop (from a TERM trap), instead of leaving them running.
- `beside suggest` no longer types after a half-typed redirect such as
  `echo hi >> `, `2> ` or `&> `, which it took for an empty prompt. It
  also remembers the cowork shell's prompt, so text typed after it that
  happens to end in `$ ` or `% ` isn't taken for an empty line either.
- `beside next` keeps its place once the cowork shell's scrollback is full
  and Rex drops its oldest lines; before, it could miss, cut or repeat
  output.
- `beside resume --search` finds conversations whose subagents match the
  words too; it often found nothing before.
- `beside resume ID` and `--thread ID` take an exact id first and refuse a
  prefix several conversations share ("ambiguous id") or an empty one,
  instead of opening the newest match.
- `beside handoff` finds a Claude Code pane's own conversation by its
  session, and refuses (listing the candidates for `--thread`) when other
  agents of the same kind are busy in the same folder, instead of taking
  the newest conversation there, which could be another agent's.
- Conversation titles are cut between characters, not inside one.
- The palette's file pickers list files outside Git when the folder is in
  a hidden one (`~/.config/nvim`), and keep paths whole from `/` or a
  folder given with a trailing slash.
- `beside agents` shows `SAME CHECKOUT` for a repository with no commits.
- A bare `beside close` (and the palette's Close finished panes) no longer
  closes an agent conversation opened by `beside handoff` or `beside
resume`. Close it by its label.
- A state file that can't be read is moved aside (`panes.json.bad.TIME`,
  with a warning in Rex's log) instead of being written over, which lost
  every other session's panes. A failed write is reported instead of
  renamed into place.
- A pane Rex fails to close stays recorded, so beside can still close it
  later; replacing such a pane fails and leaves the old one.
- Two `beside` calls waiting on a stale state lock no longer both take
  it, and a call no longer removes a lock another call holds.
- Starting a Neovim editor no longer deletes the socket of an editor
  another tab just started.
- Two `beside run LABEL` at once in one tab leave one pane, not two.
- `beside suggest` types into a shell whose prompt ends in a Nerd Font icon
  (as tide, starship and oh-my-posh themes do). It refused before, saying
  the line wasn't empty.
- `beside suggest` no longer warns "the line doesn't show the suggestion as
  sent" when a long command wraps onto the next row of a narrow pane.

- `beside watch` says in its header how long ago the output last changed
  (`changed 6m ago`), so a stalled rollout stands out. The skill tells
  agents which tools give a readable pane for Argo CD syncs and rollouts
  (`argocd app get`, `kubectl status`, `hwatch`) and how to write a status
  command people can read at a glance.
- The README splits requirements into required and optional, and lists
  Atuin and the tools for readable watch panes.
- `beside cowork` opens the shared shell on the right of your pane instead
  of the left, where your other side panes go. It still never joins their
  stack: it isn't evened out with them or replaced.
- With the cowork shell open, side panes on the right open after it, so
  the shell always sits next to your pane, whichever opened first.
- `beside handoff AGENT` continues your agent's conversation in another
  agent (`claude`, `codex`, `pi`, `opencode`) in a pane beside you, and
  `beside resume THREAD` (or `--search WORDS`) reopens an earlier one, with
  the threads [Atuin](https://atuin.sh) 18.25+ captures. The palette has
  both (Hand Off Conversation…, Resume Conversation…), agents use them under
  the new `threads` feature, and `beside doctor` says whether atuin is
  there. A pane holding a conversation is never replaced.
- `beside` takes commands: `beside run LABEL -- CMD`, `beside watch`,
  `beside wait`, `beside show FILE.md`, `beside edit`, `beside review`,
  `beside comments`, `beside status`, `beside close`, `beside cowork`,
  `beside suggest`, `beside next`, `beside agents`, `beside features`,
  `beside doctor` and `beside version`. `beside help COMMAND` (or
  `beside COMMAND --help`) shows one command's options.
- A bare word that is neither a command nor a Markdown file is an error,
  instead of creating a file with that name.
- The README is shorter; configuration, viewers, review tools and the
  palette actions moved to `docs/configuration.md`. The agent skill keeps
  the shared shell's details in `cowork.md`, read only when it is used.
- Panes opened at the same time, by several agents or a script, are all
  recorded. Before, one could be lost from the state file, and `beside`
  then refused to close it or reuse its label.
- When the state file can't be saved, `beside` says so and closes the pane
  it just opened, instead of leaving a pane it would never touch again.
- The state file no longer grows forever: entries of sessions this Rex
  server doesn't know are dropped a week after their last save.
- Every `git` call uses the `git` on your `PATH`, as other programs do.
  Before, reviews and the palette always ran `/usr/bin/git` and `--agents`
  searched a fixed list of folders, which missed Nix and other installs.
- Closing a `--watch` pane stops its status command and removes its temp
  files; before, both were left behind.
- A `beside` command and the module loaded in Rex now only need the same
  protocol, not the same version, so a patch release keeps working until
  `rex config reload`. `beside --doctor` warns about the difference.
- Review comments are matched to the review by their UTC time, whatever
  format tuicr writes it in (a space or `T`, fractions, an offset).
- `beside --next` looks at the cowork shell less often the longer nothing
  happens (every 0.5s, then 1s, then 2s).
- For contributors: each Lua module keeps its functions in its own table
  (`core.module("panes")`) instead of one shared internal table.
- For contributors: CI runs the pane, layout, state and cowork logic
  against a fake Rex (`tests/fake_rex.lua`), so it no longer needs a live
  Rex server to catch regressions there.

## 0.1.0 (2026-11-30)

First release.

- `beside LABEL -- CMD` runs a command in a pane beside the caller without
  taking focus. Running it again with the same label replaces that pane
  once its command has ended; `--force` stops a running one first. It only
  replaces panes it opened, never one you labelled yourself. The command
  runs with your `PATH`.
- `beside --review` opens your review tool (tuicr) on the repository's
  uncommitted changes, or `--commits REVSET`, beside you. With `-w` it waits
  until you close the review and prints your comments: a summary line, then
  each under its file and line (`--json` for JSON). `--timeout` exits 75
  while it is still open, and `beside --review-comments -w` keeps waiting.
  Only comments from this review are printed (`--all` adds earlier ones).
  `setup{ review_tool = ... }` names a tool or describes another with an
  open and a comments command; `--doctor` shows the one in use.
- `beside --agents` lists the other coding agents in Rex with their state,
  folder and branch, and marks one working in your git checkout. The skill
  tells agents to use their own worktree then, and to remove it after the
  merge.
- `beside FILE.md`, or Markdown piped to `beside`, shows Markdown in your
  terminal viewer: `setup{ markdown_viewer = {...} }`, else the first of
  leaf, glow, bat and less it finds.
- `-p right` puts a pane in a column on the right and `-p below` in a row
  under your pane; a tab can have both. Without `-p` a pane goes where the
  last one went. The first one goes by your pane's shape on screen, measured
  in pixels so it holds on any display, scale and font: on the right when
  your pane is at least half again as wide as it is tall, else below. The
  first pane in a place takes `ratio`% of your pane; later ones share that
  space evenly, replacing one keeps its place, and closing one evens out the
  rest. A new pane that would be smaller than 30 columns or 6 rows goes in
  the other place instead when that one has room, with a note on stderr.
- `beside --edit FILE[:LINE[:COL]]...` opens files in your editor
  (`$VISUAL`, `$EDITOR`, nvim, vi) beside you, at the line, and moves focus
  there (`--no-focus` keeps it). Neovim is shared: later files open in the
  same editor over its socket, keeping unsaved changes. Another editor
  gets one pane, and `--edit` refuses while it is open. A bare `--close`
  leaves the editor open, closing Neovim refuses while it has unsaved
  changes, closing another editor always refuses (it can't be checked), and
  the editor pane is never replaced.
- Command panes report their state to Rex with the Program Status Protocol
  (working, done, error with the exit status, idle), shown in Rex's tab and
  session indicators. `beside --status` lists them.
- `beside -w --timeout DUR LABEL -- CMD` waits up to DUR: if the command
  finishes, you get its output and exit status; if not, it keeps running in
  its pane and beside exits 75. `beside --wait LABEL [--timeout DUR]`
  collects the result later, from the pane, as often as you ask.
- `beside LABEL --watch [--every DUR] [--timeout DUR] [--until CHECK]
[--fail CHECK] -- STATUS-CMD` polls a status command (every 5s, for up to
  30m) in a pane that shows its latest output, until it succeeds or
  `--until` does (exit 0), `--fail` matches (1) or the time runs out (124),
  even in a round that hangs. With `-w` it waits and prints the last output
  and a closing line; `--wait LABEL` collects it later.
- `-w` waits for the command, prints what the pane shows and exits with the
  command's status.
- `beside --close [LABEL]` (a bare one leaves running commands open unless
  `--force`), `--doctor` and `--version`.
- When Rex runs a rex-beside module of another version than the command
  (an update without `rex config reload`), `beside` stops with one line
  saying so.
- Actions `beside_run`, `beside_markdown`, `beside_edit`, `beside_status`,
  `beside_close` and `beside_info`, grouped as "Beside" in the command
  palette. From the palette, Run Command Beside… asks for a command, Show
  Markdown Beside… and Edit File Beside… pick a file in the repository
  (the most recently changed first, with how long ago), Side Panes…
  lists the side panes with their state, then focuses, zooms or closes the
  one you pick, Close Side Panes… asks whether to close the finished
  panes, all of them or one, Review Changes Beside… asks whether to review
  uncommitted changes, staged ones (when the tool can) or the branch
  against main, and Other Agents… lists the other agents and focuses the
  one you pick.
- `beside --cowork` opens a shared shell on the left of your pane, your
  normal login shell, for deploys and production changes you run by hand
  with an agent beside you. `--suggest TEXT` types a command at your empty
  prompt without pressing Enter (exit 3 when it isn't safe), and `--next`
  waits for what happens there and prints it. Agents offer it on their own
  (agent feature `cowork`).
- Outside Rex, `beside -- CMD` runs the command in the current terminal;
  everything else says it needs Rex.
- `setup{}` warns about unknown or invalid options and uses the defaults.
- `demo/run.sh`, a guided tour of the features on a sample project.
- The `rex-beside` agent skill, a Claude Code and a Codex plugin, and
  `install.sh --skills` for installing it without a marketplace, which also
  adds the session-start hook to Claude Code's `settings.json` and Codex's
  `hooks.json`.
  The skill tells agents to open a progress pane for slow work
  (infrastructure changes, builds, long tests, migrations, CI), wait for the
  real end state, and report how it ended; `slow-work.md` holds a few recipes
  and the pattern for any other tool. It also tells them to show diffs, plans,
  reports and files beside you instead of pasting them into chat, and
  `beside --review` opens your changes when you ask to see them.
- Both plugins have a session-start hook: in a Rex pane, it tells
  the agent to use beside on its own and which features are off, so you
  don't have to remind it.
- `setup{ agent = { ... } }` turns off features agents use on their own
  (`changes`, `plans`, `output`, `slow_work`, `files`, `agents`); an agent
  then uses one only when you ask for a pane. `beside --features` lists
  them and `--doctor` names the ones that are off.
